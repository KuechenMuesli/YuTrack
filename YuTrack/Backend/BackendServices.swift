import Foundation

// Die App spricht ausschliesslich mit diesen Protokollen. Welcher Dienst dahinter steht, weiss
// genau ein Ordner (`Backend/Supabase`) -- ein Wechsel tauscht die Implementierung, nicht die
// Aufrufstellen.
nonisolated protocol AccountService: Sendable {
    // Apple liefert das Identitaets-Token, der Server prueft es gegen Apples Schluessel. Die
    // Nonce reist mit, weil Apple nur ihren Hash im Token ablegt: erst der Rohwert beweist, dass
    // das Token zu genau dieser Anmeldung gehoert und nicht abgefangen wurde.
    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession
    func signUp(email: String, password: String) async throws -> RemoteSession
    func signIn(email: String, password: String) async throws -> RemoteSession
    func sendPasswordReset(email: String) async throws
    func refresh(_ session: RemoteSession) async throws -> RemoteSession
    func signOut(_ session: RemoteSession) async throws
}

nonisolated protocol ProfileService: Sendable {
    func ownProfile() async throws -> RemoteProfile?
    func save(_ profile: RemoteProfile) async throws
    func isUsernameAvailable(_ username: String) async throws -> Bool
    func findProfile(username: String) async throws -> RemoteProfile?
}

nonisolated protocol ShoppingInviteService: Sendable {
    func createInvite(listID: UUID, role: RemoteShoppingRole) async throws -> ShoppingInvite
    func acceptInvite(code: String) async throws -> UUID
    func invite(username: String, toList listID: UUID, role: RemoteShoppingRole) async throws -> UUID
}

nonisolated protocol ShoppingSyncService: Sendable {
    func lists(changedSince: Date?) async throws -> [RemoteShoppingList]
    func items(inLists listIDs: [UUID], changedSince: Date?) async throws -> [RemoteShoppingItem]
    func upsert(lists: [RemoteShoppingList]) async throws
    func upsert(items: [RemoteShoppingItem]) async throws
    func members(ofList listID: UUID) async throws -> [RemoteShoppingMember]
    func setMember(_ member: RemoteShoppingMember) async throws
    func removeMember(userID: UUID, fromList listID: UUID) async throws
    func upsertOwnProfile(_ profile: RemoteProfile) async throws
}

// Solange kein Server hinterlegt ist, laeuft die App wie bisher weiter: jeder Aufruf sagt
// deutlich, dass es keinen gibt, statt still nichts zu tun -- ein stiller Rueckfall sieht wie ein
// gelungener Abgleich aus.
nonisolated struct UnconfiguredAccountService: AccountService {
    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func signUp(email: String, password: String) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func signIn(email: String, password: String) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func sendPasswordReset(email: String) async throws {
        throw BackendError.notConfigured
    }

    func refresh(_ session: RemoteSession) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func signOut(_ session: RemoteSession) async throws {
        throw BackendError.notConfigured
    }
}

nonisolated struct UnconfiguredProfileService: ProfileService {
    func ownProfile() async throws -> RemoteProfile? { throw BackendError.notConfigured }
    func save(_ profile: RemoteProfile) async throws { throw BackendError.notConfigured }
    func isUsernameAvailable(_ username: String) async throws -> Bool { throw BackendError.notConfigured }
    func findProfile(username: String) async throws -> RemoteProfile? { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredShoppingInviteService: ShoppingInviteService {
    func createInvite(listID: UUID, role: RemoteShoppingRole) async throws -> ShoppingInvite { throw BackendError.notConfigured }
    func acceptInvite(code: String) async throws -> UUID { throw BackendError.notConfigured }
    func invite(username: String, toList listID: UUID, role: RemoteShoppingRole) async throws -> UUID { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredShoppingSyncService: ShoppingSyncService {
    func lists(changedSince: Date?) async throws -> [RemoteShoppingList] { throw BackendError.notConfigured }
    func items(inLists listIDs: [UUID], changedSince: Date?) async throws -> [RemoteShoppingItem] { throw BackendError.notConfigured }
    func upsert(lists: [RemoteShoppingList]) async throws { throw BackendError.notConfigured }
    func upsert(items: [RemoteShoppingItem]) async throws { throw BackendError.notConfigured }
    func members(ofList listID: UUID) async throws -> [RemoteShoppingMember] { throw BackendError.notConfigured }
    func setMember(_ member: RemoteShoppingMember) async throws { throw BackendError.notConfigured }
    func removeMember(userID: UUID, fromList listID: UUID) async throws { throw BackendError.notConfigured }
    func upsertOwnProfile(_ profile: RemoteProfile) async throws { throw BackendError.notConfigured }
}
