import Foundation
import UIKit

// In welcher Umgebung dieses Geraetetoken gilt. Ein Build aus Xcode spricht die Sandbox,
// TestFlight und App Store die Produktion -- am falschen Host antwortet APNs mit
// "BadDeviceToken" und sonst nichts. Die verlaessliche Quelle ist dasselbe eingebettete Profil,
// aus dem auch `SiriEntitlement` liest.
nonisolated enum PushEnvironment {
    static let sandbox = "sandbox"
    static let production = "production"

    static let current: String = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let value = SiriEntitlement.entitlements(inProfile: data)?["aps-environment"] as? String
        else {
            return sandbox
        }
        return value == production ? production : sandbox
    }()
}

// Das Geraetetoken von APNs. Ohne es auf dem Server erreicht den Nutzer nichts, solange die App
// zu ist -- und genau dann ist eine Mitteilung ueberhaupt etwas wert.
@MainActor
final class PushRegistration {
    static let shared = PushRegistration()

    private enum Key {
        static let token = "apnsDeviceToken"
        static let registered = "apnsRegisteredState"
    }

    private let defaults = UserDefaults.standard
    private var isRunning = false

    var deviceToken: String? {
        defaults.string(forKey: Key.token)
    }

    func apply(deviceToken data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        if hex != deviceToken {
            defaults.set(hex, forKey: Key.token)
            // Ein neues Token ist fuer Apple ein anderes Geraet: der gemerkte Stand gilt nicht mehr.
            defaults.removeObject(forKey: Key.registered)
        }
        // APNs antwortet erst kurz nach dem Start -- da ist der Anstoss aus `ContentView` laengst
        // durch. Ohne diesen hier stuende das Token bis zum naechsten Start nur auf dem Geraet.
        Task { await syncIfPossible() }
    }

    // Geschickt wird nur, was sich geaendert hat. Ohne diesen Vergleich liefe bei jedem Start und
    // jedem Wechsel nach vorn eine Anfrage mit, die nichts bewirkt.
    func syncIfPossible() async {
        guard BackendEnvironment.shared.isConfigured, !isRunning, let deviceToken else { return }
        isRunning = true
        defer { isRunning = false }

        let token = RemotePushToken(
            token: deviceToken,
            environment: PushEnvironment.current,
            locale: Locale.current.language.languageCode?.identifier ?? "de",
            // Aus dem Abzug in den `UserDefaults` und nicht aus `UserSettings`: hierher kommt der
            // Aufruf auch aus dem App-Delegate, und dort gibt es keine Ansicht und kein Modell.
            shoppingItemsEnabled: NotificationPreferences.current.shoppingItemsEnabled,
            mentionsEnabled: NotificationPreferences.current.mentionsEnabled
        )

        let state = Self.state(of: token)
        guard defaults.string(forKey: Key.registered) != state else { return }

        do {
            try await BackendEnvironment.shared.shopping.registerPushToken(token)
            defaults.set(state, forKey: Key.registered)
        } catch {
            print("[YuTrack] Push: Token nicht hinterlegt -- \(error.localizedDescription)")
        }
    }

    // Beim Abmelden, **vor** dem Beenden der Sitzung: danach gibt es kein Token mehr, mit dem sich
    // die Zeile noch entfernen liesse -- und der Vorige bekaeme weiter Mitteilungen auf ein
    // Geraet, das ihm nicht mehr gehoert.
    func forget() async {
        defaults.removeObject(forKey: Key.registered)
        guard BackendEnvironment.shared.isConfigured, let deviceToken else { return }
        try? await BackendEnvironment.shared.shopping.forgetPushToken(deviceToken)
    }

    private static func state(of token: RemotePushToken) -> String {
        "\(token.token)|\(token.environment)|\(token.locale)|\(token.shoppingItemsEnabled)|\(token.mentionsEnabled)"
    }
}
