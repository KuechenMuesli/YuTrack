import AuthenticationServices
import Foundation
import SwiftData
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
    private(set) var displayName: String?
    private(set) var infoMessage: String?
    // Was der Server ueber das Konto sagt. Die Mail einer Apple-Anmeldung kennt nur er: der
    // Schluesselbund haelt die Adresse des allerersten Males, geteilt oder weitergeleitet.
    private(set) var accountEmail: String?
    // Drei Zustaende, nicht zwei: solange die Antwort des Servers aussteht oder ausgeblieben ist,
    // wird der Weg zum Passwort **gezeigt**. Ihn wegen einer misslungenen Abfrage zu verstecken
    // hiesse, eine vorhandene Funktion still zu entfernen.
    private(set) var hasPasswordIdentity: Bool?
    // Beigetreten, ohne sich anzumelden. Der Einkauf laeuft damit vollstaendig; alles andere
    // haengt an einem richtigen Konto.
    private(set) var isGuest = false

    var canChangePassword: Bool { hasPasswordIdentity != false }
    // Der Rueckweg aus der Zuruecksetzen-Mail. Gesetzt, sobald der Link die App geoeffnet hat --
    // die Oberflaeche fragt daraufhin nach dem neuen Passwort, egal wo man gerade steht.
    var requiresNewPassword = false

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
        // Das Geraetetoken zuerst, danach die Sitzung: ohne sie liesse sich die Zeile nicht mehr
        // entfernen, und der Vorige bekaeme weiter Mitteilungen auf ein fremdes Geraet.
        Task {
            await PushRegistration.shared.forget()
            await sessions?.discard()
        }

        AppleAccountStore.clear()
        state = .signedOut
        displayName = nil
        errorMessage = nil
        accountEmail = nil
        hasPasswordIdentity = nil
        isGuest = false
        requiresNewPassword = false
    }

    // Wie `signOut`, aber ohne die Meldung zu loeschen: der Aufrufer will gerade sagen, **warum**
    // es nicht geklappt hat.
    private func signOutQuietly() async {
        await backend.sessions?.discard()
        AppleAccountStore.clear()
        state = .signedOut
        displayName = nil
        accountEmail = nil
        hasPasswordIdentity = nil
        isGuest = false
    }

    // --- Anmeldung mit E-Mail und Passwort

    func signIn(email: String, password: String) async {
        await run { [self] in
            let session = try await backend.account.signIn(email: email, password: password)
            await adopt(session, email: email, preferredName: nil)
        }
    }

    // Beitreten, ohne sich anzumelden: erst eine anonyme Sitzung, dann der Code. In dieser
    // Reihenfolge, weil `accept_shopping_invite` ein `auth.uid()` braucht -- ohne Sitzung gaebe es
    // keine, unter der die Mitgliedschaft entstehen koennte.
    //
    // Scheitert der Code, wird die gerade entstandene Sitzung wieder beendet: sonst bliebe ein
    // leeres Gastkonto zurueck, das niemandem gehoert und in keiner Liste steht.
    func joinAsGuest(inviteCode: String, name: String, in modelContext: ModelContext) async -> UUID? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = String(localized: "Bitte gib einen Namen an.")
            return nil
        }
        guard let code = InviteCode.extract(from: inviteCode) else {
            errorMessage = String(localized: "Diesen Code gibt es nicht oder er gilt nicht mehr.")
            return nil
        }

        var joinedList: UUID?
        await run { [self] in
            let session = try await backend.account.signInAnonymously()
            // **Sofort**, nicht erst im ersten Abgleich: dieser Weg endet in der Liste, und dort
            // wird als Erstes getippt. Lief das Leeren des Vorbesitzer-Bestands erst danach, nahm
            // es die gerade erfassten Artikel mit -- sie verschwanden wortlos und kamen nie auf
            // dem Server an.
            _ = AccountScope.adopt(userID: session.userID, in: modelContext)
            await adopt(session, email: nil, preferredName: trimmedName)
            do {
                joinedList = try await backend.invites.acceptInvite(code: code)
                isGuest = true
            } catch {
                await signOutQuietly()
                throw error
            }
        }
        return joinedList
    }

    // Aus dem Gastkonto ein echtes -- dieselbe Nutzerkennung, also bleibt jede Mitgliedschaft und
    // jeder angelegte Artikel erhalten. Deshalb **kein** `adopt`: das wuerde den lokalen Bestand
    // leeren, weil es einen Kontowechsel annimmt.
    func upgradeToAccount(email: String, password: String) async -> Bool {
        var succeeded = false
        await run { [self] in
            try await backend.account.upgradeToAccount(email: email, password: password)
            succeeded = true
        }
        if succeeded {
            await refreshAccountDetails()
            infoMessage = String(localized: "Dein Konto ist jetzt gesichert.")
        }
        return succeeded
    }

    // Gibt zurueck, wie es ausgegangen ist -- die Anmeldemaske zeigt danach etwas anderes: bei
    // einer ausstehenden Bestaetigung eine Nachricht statt eines weiteren Feldes.
    enum SignUpResult {
        case signedIn
        case confirmationRequired
        case failed
    }

    @discardableResult
    func signUp(email: String, password: String, name: String) async -> SignUpResult {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "Bitte gib einen Namen an.")
            return .failed
        }

        var result = SignUpResult.failed
        await run { [self] in
            switch try await backend.account.signUp(email: email, password: password) {
            case let .signedIn(session):
                await adopt(session, email: email, preferredName: trimmed)
                result = .signedIn
            case .confirmationRequired:
                // Der Name muss die Wartezeit ueberstehen: setzen laesst er sich erst mit einer
                // Sitzung, und die gibt es erst nach der Bestaetigung.
                Self.pendingName = trimmed
                result = .confirmationRequired
            }
        }
        return result
    }

    // Bewusst in den UserDefaults und nicht im Speicher: zwischen Registrierung und Bestaetigung
    // liegt ein Wechsel in die Mail-App, und die App kann in der Zeit beendet werden.
    private static var pendingName: String? {
        get { UserDefaults.standard.string(forKey: "pendingDisplayName") }
        set { UserDefaults.standard.set(newValue, forKey: "pendingDisplayName") }
    }

    // Der Weg zurueck aus der Bestaetigungs- oder Zuruecksetzen-Mail. Die Sitzung steckt fertig
    // im Link -- es braucht keinen weiteren Ruf zum Server.
    func handleAuthCallback(_ url: URL) async {
        guard let result = AuthCallback.parse(url) else { return }

        if let errorDescription = result.errorDescription {
            errorMessage = errorDescription
            return
        }

        guard let session = result.session else {
            errorMessage = String(localized: "Dieser Link ist abgelaufen oder wurde schon benutzt.")
            return
        }

        await adopt(session, email: AppleAccountStore.load()?.email, preferredName: nil)

        if result.kind == .recovery {
            requiresNewPassword = true
        }
    }

    // Wird beim Start und nach jeder Anmeldung erfragt: ohne diese Antwort wuesste die App
    // weder die richtige Mailadresse noch, ob das Konto ueberhaupt ein Passwort hat.
    func refreshAccountDetails() async {
        guard backend.isConfigured, isSignedIn else { return }
        guard let user = try? await backend.account.currentUser() else { return }
        accountEmail = user.email
        hasPasswordIdentity = user.hasPassword
        isGuest = user.isAnonymous
    }

    // `nil`, wenn der Server nicht antwortet: dann fragt die Maske wieder selbst nach, statt zu
    // raten und den Nutzer in den falschen Zweig zu schicken.
    func accountExists(email: String) async -> Bool? {
        guard backend.isConfigured else { return nil }
        return try? await backend.account.accountExists(email: email)
    }

    // Die Dateien zuerst und einzeln: Storage laesst kein Loeschen ueber die Datenbank mehr zu,
    // und nach dem Konto gaebe es kein Token mehr, mit dem sich die API noch aufrufen liesse.
    // Eine Datei, die dabei nicht weggeht, haelt das Loeschen nicht auf -- ein Konto, das wegen
    // eines liegengebliebenen Bildes bestehen bleibt, waere das schlechtere Ergebnis.
    func deleteAccount(removing files: [AccountFileCleanup.File]) async -> Bool {
        for file in files {
            do {
                switch file {
                case let .profilePhoto(path):
                    try await backend.images.deleteProfilePhoto(path: path)
                case let .shoppingImage(path):
                    try await backend.images.delete(path: path)
                case let .financeAttachment(path):
                    try await backend.finance.deleteAttachment(path: path)
                }
            } catch {
                ShoppingSyncLog.failure(error)
            }
        }

        var deleted = false
        await run { [self] in
            try await backend.account.deleteAccount()
            deleted = true
        }
        return deleted
    }

    @discardableResult
    func updatePassword(_ newPassword: String) async -> Bool {
        guard newPassword.count >= 6 else {
            errorMessage = String(localized: "Das Passwort braucht mindestens 6 Zeichen.")
            return false
        }

        var changed = false
        await run { [self] in
            try await backend.account.updatePassword(newPassword)
            changed = true
            requiresNewPassword = false
            infoMessage = String(localized: "Passwort geändert.")
        }
        return changed
    }

    func sendPasswordReset(email: String) async {
        await run { [self] in
            try await backend.account.sendPasswordReset(email: email)
            infoMessage = String(localized: "Wir haben dir eine Mail zum Zurücksetzen geschickt.")
        }
    }

    // Der Name muss nicht eindeutig sein, also gibt es hier nichts zu pruefen ausser: nicht leer.
    func setDisplayName(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "Bitte gib einen Namen an.")
            return
        }

        await run { [self] in
            guard let userID = try await backend.sessions?.currentUserID() else { return }
            var profile = try await backend.profiles.ownProfile()
                ?? RemoteProfile(userID: userID, displayName: nil, avatarColorSlot: nil)
            profile.displayName = trimmed
            try await backend.profiles.save(profile)
            displayName = trimmed
        }
    }

    private func adopt(_ session: RemoteSession, email: String?, preferredName: String?) async {
        await backend.sessions?.adopt(session)

        let account = AppleAccountName.merged(
            existing: AppleAccountStore.load(),
            userIdentifier: session.userID.uuidString,
            fullName: preferredName,
            email: email
        )
        AppleAccountStore.save(account)
        state = .signedIn(account)

        await publishProfile(preferredName: preferredName)
    }

    // Der Name kommt bei Apple aus der Anmeldung selbst (`fullName`, nur beim allerersten Mal),
    // bei der Registrierung aus dem Formular. Danach ist er in den Einstellungen aenderbar.
    // Gefragt wird nach einer Apple-Anmeldung ausdruecklich **nicht** -- Apple sieht einen solchen
    // Zwischenschritt als ueberfluessig an.
    func publishProfile(preferredName: String? = nil) async {
        guard backend.isConfigured else { return }

        do {
            guard let userID = try await backend.sessions?.currentUserID() else { return }
            let existing = try await backend.profiles.ownProfile()
            // Der uebergebene Name gewinnt: er kommt aus dem Profil-Feld, und das ist die eine
            // Stelle, an der er gepflegt wird. Alles andere sind Rueckfaelle fuer den ersten Start.
            let account = AppleAccountStore.load()
            let name = preferredName
                ?? Self.pendingName
                ?? existing?.displayName
                ?? account?.fullName
                ?? DisplayNameSuggestion.fromEmail(account?.email)
            Self.pendingName = nil

            if let existing, existing.displayName == name || name == nil {
                displayName = existing.displayName
                return
            }

            var profile = existing ?? RemoteProfile(userID: userID, displayName: nil, avatarColorSlot: nil)
            profile.displayName = name
            try await backend.profiles.save(profile)
            displayName = name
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
                await self?.publishProfile()
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
