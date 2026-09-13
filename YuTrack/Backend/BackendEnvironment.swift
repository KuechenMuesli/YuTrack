import CryptoKit
import Foundation

// Apple legt im Identitaets-Token nur den **Hash** der Nonce ab. Der Server vergleicht ihn mit
// dem Rohwert, den die App mitschickt -- erst das beweist, dass das Token zu genau dieser
// Anmeldung gehoert und nicht aus einer fremden abgefangen wurde.
nonisolated enum AppleSignInNonce {
    static func random(length: Int = 32) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        result.reserveCapacity(length)
        for _ in 0..<length {
            result.append(alphabet[Int.random(in: 0..<alphabet.count)])
        }
        return result
    }

    static func hashed(_ nonce: String) -> String {
        SHA256.hash(data: Data(nonce.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

nonisolated enum RemoteSessionStore {
    private static let service = "de.paul-simon.YuTrack.backendSession"
    private static let account = "current"

    static func load() -> RemoteSession? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }

        return try? JSONDecoder().decode(RemoteSession.self, from: data)
    }

    static func save(_ session: RemoteSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }

        let query = baseQuery()
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private static func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

// Ein Akteur, weil mehrere Abrufe gleichzeitig eine abgelaufene Sitzung bemerken koennen: ohne
// diese Serialisierung erneuern sie alle gleichzeitig, und alle bis auf einen bekommen fuer ihr
// Erneuerungs-Token eine Abfuhr.
actor BackendSessionProvider: SupabaseSessionProviding {
    private var accountService: AccountService
    private var session: RemoteSession?

    init(accountService: AccountService, session: RemoteSession? = RemoteSessionStore.load()) {
        self.accountService = accountService
        self.session = session
    }

    nonisolated func attach(accountService: AccountService) {
        Task { await setAccountService(accountService) }
    }

    private func setAccountService(_ service: AccountService) {
        accountService = service
    }

    func adopt(_ session: RemoteSession) {
        self.session = session
        RemoteSessionStore.save(session)
    }

    func discard() {
        session = nil
        RemoteSessionStore.clear()
    }

    func currentUserID() async throws -> UUID {
        guard let session else { throw BackendError.notSignedIn }
        return session.userID
    }

    func accessToken() async throws -> String {
        guard let session else { throw BackendError.notSignedIn }
        guard session.isExpired() else { return session.accessToken }

        let refreshed = try await accountService.refresh(session)
        adopt(refreshed)
        return refreshed.accessToken
    }
}

// Die eine Stelle, die entscheidet, wer hinter den Protokollen steht. Ohne hinterlegten Dienst
// bleibt es bei den `Unconfigured`-Fassungen, und die App laeuft wie bisher rein lokal weiter.
@MainActor
final class BackendEnvironment {
    static let shared = BackendEnvironment()

    let isConfigured: Bool
    let account: AccountService
    let shopping: ShoppingSyncService
    let profiles: ProfileService
    let entitlements: EntitlementService
    let invites: ShoppingInviteService
    let images: ShoppingImageService
    let finance: FinanceSyncService
    let financeGroups: FinanceGroupService
    let nutrition: NutritionSyncService
    let communityLayouts: CommunityLayoutService
    let sessions: BackendSessionProvider?

    init(configuration: SupabaseConfiguration? = SupabaseConfiguration.fromBundle()) {
        guard let configuration else {
            isConfigured = false
            account = UnconfiguredAccountService()
            shopping = UnconfiguredShoppingSyncService()
            profiles = UnconfiguredProfileService()
            entitlements = UnconfiguredEntitlementService()
            invites = UnconfiguredShoppingInviteService()
            images = UnconfiguredShoppingImageService()
            finance = UnconfiguredFinanceSyncService()
            financeGroups = UnconfiguredFinanceGroupService()
            nutrition = UnconfiguredNutritionSyncService()
            communityLayouts = UnconfiguredCommunityLayoutService()
            sessions = nil
            return
        }

        let transport = SupabaseTransport(configuration: configuration)
        // Das Erneuern der Sitzung braucht den Anmeldedienst, das Aendern des Passworts braucht
        // die Sitzung -- deshalb kennt der Anbieter den Dienst erst nach dessen Aufbau.
        let sessionProvider = BackendSessionProvider(accountService: UnconfiguredAccountService())
        let accountService = SupabaseAccountService(transport: transport, sessions: sessionProvider)
        sessionProvider.attach(accountService: accountService)

        isConfigured = true
        account = accountService
        shopping = SupabaseShoppingService(transport: transport, sessions: sessionProvider)
        profiles = SupabaseProfileService(transport: transport, sessions: sessionProvider)
        entitlements = SupabaseEntitlementService(transport: transport, sessions: sessionProvider)
        invites = SupabaseInviteService(transport: transport, sessions: sessionProvider)
        images = SupabaseImageService(transport: transport, sessions: sessionProvider)
        finance = SupabaseFinanceService(transport: transport, sessions: sessionProvider)
        financeGroups = SupabaseFinanceGroupService(transport: transport, sessions: sessionProvider)
        nutrition = SupabaseNutritionService(transport: transport, sessions: sessionProvider)
        communityLayouts = SupabaseCommunityLayoutService(transport: transport, sessions: sessionProvider)
        sessions = sessionProvider
    }
}
