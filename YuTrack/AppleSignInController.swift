import AuthenticationServices
import Foundation
import Observation

nonisolated enum AppleSignInEntitlement {
    static let key = "com.apple.developer.applesignin"

    // Dieselbe Absicherung wie bei Siri: die Berechtigung steht in der Entitlements-Datei, wirksam
    // ist sie aber erst, wenn sie auch im Provisioning-Profil steht. Fehlt sie dort, meldet
    // AuthenticationServices nur einen unbrauchbaren Fehler -- die Anmeldung bleibt dann aus,
    // statt einen Knopf anzubieten, der nie funktioniert.
    static let isActive: Bool = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            return true
        }
        guard let entitlements = SiriEntitlement.entitlements(inProfile: data) else { return false }
        if let values = entitlements[key] as? [String] { return !values.isEmpty }
        return entitlements[key] as? Bool ?? false
    }()
}

@MainActor
@Observable
final class AppleSignInController {
    enum State: Equatable {
        case unknown
        case signedOut
        case signedIn(AppleAccount)
    }

    private(set) var state: State = .unknown
    private(set) var errorMessage: String?

    var account: AppleAccount? {
        guard case let .signedIn(account) = state else { return nil }
        return account
    }

    var isSignedIn: Bool { account != nil }

    init() {
        state = AppleAccountStore.load().map(State.signedIn) ?? .signedOut
    }

    // Apple beantwortet eine zurueckgezogene Anmeldung nicht von sich aus: der Zustand muss beim
    // Start und bei jeder Rueckkehr in den Vordergrund erfragt werden.
    func refreshCredentialState() async {
        guard let account else { return }

        let provider = ASAuthorizationAppleIDProvider()
        guard let credentialState = try? await provider.credentialState(forUserID: account.userIdentifier) else {
            return
        }

        switch credentialState {
        case .authorized:
            break
        case .revoked, .notFound:
            signOut()
        default:
            break
        }
    }

    func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                errorMessage = String(localized: "Die Anmeldung hat keine Apple-Kennung geliefert.")
                return
            }
            apply(credential)
        case let .failure(error):
            // Abbrechen ist keine Fehlermeldung wert -- der Nutzer hat sich gerade dagegen
            // entschieden, und ein Hinweis daraufhin wirkt wie ein Vorwurf.
            if (error as? ASAuthorizationError)?.code == .canceled {
                errorMessage = nil
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        AppleAccountStore.clear()
        state = .signedOut
        errorMessage = nil
    }

    func clearError() {
        errorMessage = nil
    }

    private func apply(_ credential: ASAuthorizationAppleIDCredential) {
        let account = AppleAccountName.merged(
            existing: AppleAccountStore.load(),
            userIdentifier: credential.user,
            fullName: AppleAccountName.display(from: credential.fullName),
            email: credential.email
        )

        AppleAccountStore.save(account)
        state = .signedIn(account)
        errorMessage = nil
    }
}
