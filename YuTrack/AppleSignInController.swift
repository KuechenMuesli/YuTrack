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
    private(set) var isExchangingSession = false

    private let backend: BackendEnvironment
    // Der Rohwert der Nonce bleibt hier, bis die Antwort da ist: im Token steht nur ihr Hash, und
    // der Server braucht beides, um die Anmeldung dieser App zuzuordnen.
    private var pendingNonce: String?

    var account: AppleAccount? {
        guard case let .signedIn(account) = state else { return nil }
        return account
    }

    var isSignedIn: Bool { account != nil }

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
        state = AppleAccountStore.load().map(State.signedIn) ?? .signedOut
    }

    // Vor jedem Anmeldeversuch neu: eine wiederverwendete Nonce macht genau die Zuordnung
    // wertlos, fuer die es sie gibt.
    func prepareRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = AppleSignInNonce.random()
        pendingNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = AppleSignInNonce.hashed(nonce)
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
        let sessions = backend.sessions
        Task { await sessions?.discard() }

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

        exchangeForBackendSession(credential)
    }

    // Die Anmeldung an der App gilt auch ohne Server -- solange die Daten lokal liegen, waere ein
    // Fehlschlag hier kein Grund, den Nutzer wieder auszusperren. Deshalb wird der Tausch nur
    // versucht und sein Ergebnis gemeldet, nicht erzwungen.
    private func exchangeForBackendSession(_ credential: ASAuthorizationAppleIDCredential) {
        guard backend.isConfigured,
              let sessions = backend.sessions,
              let nonce = pendingNonce,
              let tokenData = credential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8)
        else {
            pendingNonce = nil
            return
        }

        pendingNonce = nil
        isExchangingSession = true

        let service = backend.account
        Task { [weak self] in
            defer { Task { @MainActor in self?.isExchangingSession = false } }
            do {
                let session = try await service.signInWithApple(identityToken: identityToken, nonce: nonce)
                await sessions.adopt(session)
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
