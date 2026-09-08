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
final class AccountController {
    enum State: Equatable {
        case unknown
        case signedOut
        case signedIn(AppleAccount)
    }

    private(set) var state: State = .unknown
    private(set) var errorMessage: String?
    private(set) var isWorking = false
    private(set) var username: String?
    private(set) var infoMessage: String?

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
        username = nil
        errorMessage = nil
    }

    // --- Anmeldung mit E-Mail und Passwort

    func signIn(email: String, password: String) async {
        await run { [self] in
            let session = try await backend.account.signIn(email: email, password: password)
            await adopt(session, email: email, preferredUsername: nil)
        }
    }

    // Der gewuenschte Benutzername wird **vor** dem Anlegen geprueft: sonst steht das Konto
    // bereits, und der Nutzer bekommt als erstes eine Fehlermeldung ueber etwas, das er beim
    // Registrieren schon eingegeben hatte.
    func signUp(email: String, password: String, username desiredUsername: String) async {
        let normalized = Username.normalize(desiredUsername)
        guard Username.isValid(normalized) else {
            errorMessage = BackendError.usernameInvalid.errorDescription
            return
        }

        await run { [self] in
            switch try await backend.account.signUp(email: email, password: password) {
            case let .signedIn(session):
                await adopt(session, email: email, preferredUsername: normalized)
            case .confirmationRequired:
                // Der Wunschname muss die Wartezeit ueberstehen: gesetzt werden kann er erst mit
                // einer Sitzung, und die gibt es erst nach der Bestaetigung.
                Self.pendingUsername = normalized
                infoMessage = String(localized: "Bestätige die Mail, die wir dir geschickt haben, und melde dich dann an.")
            }
        }
    }

    // Bewusst in den UserDefaults und nicht im Speicher: zwischen Registrierung und Bestaetigung
    // liegt ein Wechsel in die Mail-App, und die App kann in der Zeit beendet werden.
    private static var pendingUsername: String? {
        get { UserDefaults.standard.string(forKey: "pendingUsername") }
        set { UserDefaults.standard.set(newValue, forKey: "pendingUsername") }
    }

    func sendPasswordReset(email: String) async {
        await run { [self] in
            try await backend.account.sendPasswordReset(email: email)
            infoMessage = String(localized: "Wir haben dir eine Mail zum Zurücksetzen geschickt.")
        }
    }

    func setUsername(_ candidate: String) async {
        let normalized = Username.normalize(candidate)
        guard Username.isValid(normalized) else {
            errorMessage = BackendError.usernameInvalid.errorDescription
            return
        }

        await run { [self] in
            guard try await backend.profiles.isUsernameAvailable(normalized) else {
                throw BackendError.usernameTaken
            }
            guard let existing = try await backend.profiles.ownProfile() else { return }
            var profile = existing
            profile.username = normalized
            try await backend.profiles.save(profile)
            username = normalized
        }
    }

    private func adopt(_ session: RemoteSession, email: String?, preferredUsername: String?) async {
        await backend.sessions?.adopt(session)

        let account = AppleAccountName.merged(
            existing: AppleAccountStore.load(),
            userIdentifier: session.userID.uuidString,
            fullName: nil,
            email: email
        )
        AppleAccountStore.save(account)
        state = .signedIn(account)

        await ensureUsername(email: email, preferred: preferredUsername)
    }

    // Nach der Anmeldung mit Apple wird bewusst **nicht** nach einem Namen gefragt -- Apple sieht
    // einen solchen Zwischenschritt als ueberfluessig an. Also wird einer abgeleitet und, falls
    // vergeben, so lange durchgezaehlt, bis einer frei ist. Aendern laesst er sich danach jederzeit.
    func ensureUsername(email: String?, preferred: String? = nil) async {
        guard backend.isConfigured else { return }

        do {
            let existingProfile = try await backend.profiles.ownProfile()
            let userID = try await backend.sessions?.currentUserID()
            guard let userID else { return }
            var profile = existingProfile
                ?? RemoteProfile(userID: userID, username: nil, displayName: nil, avatarColorSlot: nil)

            if let existing = profile.username, Username.isValid(existing) {
                username = existing
                return
            }

            var candidate = preferred ?? Self.pendingUsername ?? Username.suggestion(fromEmail: email)
            Self.pendingUsername = nil
            for attempt in 0..<6 {
                if try await backend.profiles.isUsernameAvailable(candidate) {
                    profile.username = candidate
                    try await backend.profiles.save(profile)
                    username = candidate
                    return
                }
                candidate = Username.nextCandidate(after: candidate, attempt: attempt)
            }
            errorMessage = BackendError.usernameTaken.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func run(_ work: @escaping () async throws -> Void) async {
        isWorking = true
        errorMessage = nil
        infoMessage = nil
        defer { isWorking = false }

        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearError() {
        errorMessage = nil
        infoMessage = nil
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
        isWorking = true

        // Aus dem Schluesselbund und nicht aus dem Anmeldevorgang: beim zweiten Anmelden liefert
        // Apple keine Adresse mehr, gemerkt ist sie trotzdem.
        let email = AppleAccountStore.load()?.email
        let service = backend.account
        Task { [weak self] in
            defer { Task { @MainActor in self?.isWorking = false } }
            do {
                let session = try await service.signInWithApple(identityToken: identityToken, nonce: nonce)
                await sessions.adopt(session)
                await self?.ensureUsername(email: email)
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
