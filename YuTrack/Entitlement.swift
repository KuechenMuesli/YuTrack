import Foundation
import Observation
import SwiftUI

// Was bezahlt ist. Die Einkaufsliste steht bewusst **nicht** darin: sie ist der kostenlose Teil,
// und zwar ganz -- abhaken, hinzufuegen, umsortieren. Bezahlt ist an ihr allein das **Anlegen**
// einer eigenen Liste; wer eingeladen wird, macht ohne Konto und ohne Abo mit.
nonisolated enum PaidFeature: String, CaseIterable, Identifiable, Sendable {
    case calories
    case finance
    case ownShoppingLists

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .calories: "Kalorien und Makros"
        case .finance: "Finanzen"
        case .ownShoppingLists: "Eigene Einkaufslisten"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .calories: "Essen tracken, Ziele berechnen, Gewicht und Rezepte."
        case .finance: "Buchungen, Budgets, Belege und Auswertungen."
        case .ownShoppingLists: "Eigene Listen anlegen und andere dazu einladen."
        }
    }

    var systemImage: String {
        switch self {
        case .calories: "flame.fill"
        case .finance: "eurosign.circle.fill"
        case .ownShoppingLists: "cart.fill"
        }
    }
}

// Der Abzug fuer alles ohne View -- Widgets-Schnappschuss, App Intents. Dasselbe Muster wie
// `MeasurementSystem.current` und `NotificationPreferences.current`: geschrieben von
// `ContentView`, gelesen von Code, der an keinen Controller herankommt.
//
// **Im Zweifel offen**, wie ueberall hier: steht noch nichts drin, gilt es als berechtigt. Ein
// Widget, das nach einer frischen Installation "Pro noetig" sagt, obwohl es niemand geprueft hat,
// waere die falsche Antwort.
nonisolated struct ProEntitlement: Equatable, Sendable {
    var isEnforced: Bool
    var isPro: Bool

    var blocksPaidFeatures: Bool { isEnforced && !isPro }

    private static let enforcedKey = "entitlementIsEnforced"
    private static let proKey = "entitlementIsPro"

    static var current: ProEntitlement {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: proKey) != nil else {
                return ProEntitlement(isEnforced: false, isPro: true)
            }
            return ProEntitlement(
                isEnforced: defaults.bool(forKey: enforcedKey),
                isPro: defaults.bool(forKey: proKey)
            )
        }
        set {
            UserDefaults.standard.set(newValue.isEnforced, forKey: enforcedKey)
            UserDefaults.standard.set(newValue.isPro, forKey: proKey)
        }
    }
}

// Die eine Stelle, die beantwortet, ob jemand die bezahlten Funktionen benutzen darf.
//
// Zwei Dinge daran sind wichtiger als der Rest:
//
//   * **Im Zweifel offen.** Der Anfangswert ist "berechtigt", und ein misslungener Ruf zum Server
//     aendert daran nichts. Eine Schranke, die aus einem Netzfehler entsteht, nimmt dem Nutzer
//     seine eigenen Daten weg -- und zwar genau dann, wenn er ohnehin schon ein Problem hat.
//   * **Erzwungen wird erst, wenn es etwas zu kaufen gibt.** Solange `isEnforced` falsch ist --
//     und das entscheidet der Server, nicht die App --, ist jeder berechtigt. Die Schranken
//     stehen trotzdem schon im Code, damit sie nicht nachtraeglich in jede Ansicht eingefaedelt
//     werden muessen.
@MainActor
@Observable
final class EntitlementController {
    private(set) var isEnforced = false
    // Ob wirklich ein Abo laeuft. Faengt bei `true` an, damit ein misslungener Ruf zum Server
    // niemanden sperrt -- dieselbe Regel wie ueberall hier: im Zweifel offen.
    private(set) var hasSubscription = true

    private let backend: BackendEnvironment
    private var isRefreshing = false

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    var isPro: Bool {
        !isEnforced || hasSubscription
    }

    func allows(_ feature: PaidFeature) -> Bool {
        isPro
    }

    // Was Widgets und Intents lesen. Mitgeschrieben bei jeder Antwort des Servers, damit der Stand
    // dort nicht altert, waehrend die Oberflaeche laengst weiterweiss.
    var snapshot: ProEntitlement {
        ProEntitlement(isEnforced: isEnforced, isPro: isPro)
    }

    // Ob ueberhaupt von "Pro" die Rede sein soll. Solange nichts erzwungen wird, waere jeder
    // Hinweis darauf eine Werbung fuer etwas, das es nicht gibt.
    var showsUpgradePaths: Bool {
        isEnforced
    }

    func refresh() async {
        guard backend.isConfigured, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        guard let entitlement = try? await backend.entitlements.entitlement() else { return }
        isEnforced = entitlement.isEnforced
        // Der **rohe** Stand, nicht `isPro`: solange nichts erzwungen wird, ist `isPro` fuer jeden
        // wahr, und der Schalter in den Einstellungen bekaeme nie eine andere Antwort als "an".
        hasSubscription = entitlement.hasSubscription
        ProEntitlement.current = snapshot
    }

    // Den Abo-Stand des **Kontos** umlegen, nicht nur die eigene Ansicht.
    //
    // Ein lokales Flag hat genau dort nichts geholfen, wo es darauf ankommt: ob eine geteilte
    // Liste schreibgeschuetzt ist, entscheidet der Server anhand des Eigentuemers -- das sieht man
    // erst, wenn der Stand wirklich dort steht. Und das andere Geraet in der Liste merkt von einem
    // Flag hier ohnehin nichts.
    //
    // Faellt weg, sobald StoreKit steht: dann schreibt allein die Server-Notification.
    func setPro(_ isPro: Bool) async {
        guard backend.isConfigured else { return }
        do {
            hasSubscription = try await backend.entitlements.setOwnSubscription(active: isPro)
            ProEntitlement.current = snapshot
            await refresh()
        } catch {
            // Nicht verschlucken: fehlt die Funktion auf dem Server, spraenge der Schalter sonst
            // wortlos zurueck und saehe aus wie ein Fehler in der App.
            let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            print("[YuTrack] Abo-Stand nicht gesetzt: \(reason)")
        }
    }
}
