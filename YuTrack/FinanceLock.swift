import LocalAuthentication
import SwiftUI

@Observable
final class FinanceLockController {
    private(set) var isUnlocked = false
    private(set) var isAuthenticating = false
    private(set) var failureMessage: String?

    func lock() {
        isUnlocked = false
        isAuthenticating = false
        failureMessage = nil
    }

    private static func wasCancelled(_ error: Error) -> Bool {
        switch LAError.Code(rawValue: (error as NSError).code) {
        case .userCancel, .appCancel, .systemCancel: true
        default: false
        }
    }

    func authenticate() async {
        guard !isUnlocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedCancelTitle = String(localized: "Abbrechen")

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            isUnlocked = true
            failureMessage = nil
            return
        }

        do {
            isUnlocked = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: String(localized: "Entsperre deine Finanzen.")
            )
            failureMessage = isUnlocked ? nil : String(localized: "Entsperren fehlgeschlagen.")
        } catch {
            isUnlocked = false
            failureMessage = Self.wasCancelled(error) ? nil : String(localized: "Entsperren fehlgeschlagen.")
        }
    }
}

nonisolated enum FinanceLockMethod {
    case faceID
    case touchID
    case opticID
    case passcode
    case none

    static let available: FinanceLockMethod = {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
    }()

    var toggleTitle: String {
        switch self {
        case .faceID: String(localized: "Face ID erforderlich")
        case .touchID: String(localized: "Touch ID erforderlich")
        case .opticID: String(localized: "Optic ID erforderlich")
        case .passcode, .none: String(localized: "Code erforderlich")
        }
    }

    var symbolName: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .passcode, .none: "lock.fill"
        }
    }
}

struct FinanceLockGate<Content: View>: View {
    let isEnabled: Bool
    let isActive: Bool
    let accent: Color
    let lock: FinanceLockController
    @ViewBuilder var content: () -> Content

    @Environment(\.scenePhase) private var scenePhase

    private var isLocked: Bool { isEnabled && !lock.isUnlocked }

    var body: some View {
        Group {
            if isLocked {
                FinanceLockScreen(accent: accent, lock: lock)
            } else {
                content()
                    .overlay {
                        if isEnabled && scenePhase != .active {
                            FinanceLockPrivacyCover(accent: accent)
                        }
                    }
            }
        }
        .task(id: isActive) {
            guard isEnabled, isActive else { return }
            await lock.authenticate()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, isEnabled, isActive, !lock.isUnlocked else { return }
            Task { await lock.authenticate() }
        }
    }
}

private struct FinanceLockScreen: View {
    let accent: Color
    let lock: FinanceLockController

    private let method = FinanceLockMethod.available

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: method.symbolName)
                .font(.system(size: 52))
                .foregroundStyle(accent)

            Text("Finanzen sind gesperrt")
                .font(.title3.weight(.semibold))

            if let failureMessage = lock.failureMessage {
                Text(failureMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task { await lock.authenticate() }
            } label: {
                Text("Entsperren")
                    .frame(maxWidth: 220)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(lock.isAuthenticating)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct FinanceLockPrivacyCover: View {
    let accent: Color

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(accent)
        }
        .ignoresSafeArea()
        .transition(.opacity)
    }
}
