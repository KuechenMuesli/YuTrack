import Foundation

// Die App spricht ausschliesslich mit diesen Protokollen. Welcher Dienst dahinter steht, weiss
// genau ein Ordner (`Backend/Supabase`) -- ein Wechsel tauscht die Implementierung, nicht die
// Aufrufstellen.
nonisolated protocol AccountService: Sendable {
    // Apple liefert das Identitaets-Token, der Server prueft es gegen Apples Schluessel. Die
    // Nonce reist mit, weil Apple nur ihren Hash im Token ablegt: erst der Rohwert beweist, dass
    // das Token zu genau dieser Anmeldung gehoert und nicht abgefangen wurde.
    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession
    func signUp(email: String, password: String) async throws -> SignUpOutcome
    // Ein Konto ohne Anmeldung. Es ist ein echtes Konto auf dem Server -- `auth.uid()` ist
    // vorhanden, und damit funktionieren Richtlinien, Einladungen, `created_by` und die Avatare
    // unveraendert weiter. Ein Gast-Modus ganz ohne Konto haette an jeder dieser Stellen einen
    // Sonderfall gebraucht.
    func signInAnonymously() async throws -> RemoteSession
    // Aus dem Gastkonto ein echtes machen -- **dieselbe** Nutzerkennung, also bleibt alles
    // erhalten, was daran haengt: Mitgliedschaften, angelegte Artikel, das Profilbild.
    func upgradeToAccount(email: String, password: String) async throws
    func signIn(email: String, password: String) async throws -> RemoteSession
    func sendPasswordReset(email: String) async throws
    func updatePassword(_ newPassword: String) async throws
    func refresh(_ session: RemoteSession) async throws -> RemoteSession
    func signOut(_ session: RemoteSession) async throws
    func currentUser() async throws -> RemoteAccountUser
    func deleteAccount() async throws
    // Ob es zu dieser Adresse schon ein Konto gibt: sonst muesste der Nutzer selbst sagen, was er
    // ist, obwohl der Server es weiss.
    func accountExists(email: String) async throws -> Bool
}

// Wer darf was. Ein eigenes Protokoll und nicht ein Feld am Profil: Profile sind fuer alle
// sichtbar, mit denen man eine Liste teilt -- was jemand bezahlt, geht die anderen nichts an.
nonisolated protocol EntitlementService: Sendable {
    func entitlement() async throws -> RemoteEntitlement
    // Einen Kauf einreichen, wie StoreKit ihn signiert hat. Der Server prueft Apples Signatur und
    // schreibt den Stand -- die App selbst darf `subscriptions` nicht anfassen.
    func submit(signedTransaction: String) async throws -> RemoteSubscriptionState
    // Die Plaetze aller Listen und Gruppen, in denen man ist -- eine Antwort fuer beide.
    func seats() async throws -> [RemoteSeatStatus]
}

nonisolated protocol ProfileService: Sendable {
    func ownProfile() async throws -> RemoteProfile?
    func save(_ profile: RemoteProfile) async throws
}

// Bilder liegen nicht in der Tabelle: ein Bild in einer Spalte laedt bei jeder Abfrage mit, und
// die Liste wird alle acht Sekunden abgefragt.
nonisolated protocol ShoppingImageService: Sendable {
    func upload(_ data: Data, listID: UUID, itemID: UUID) async throws -> String
    func download(path: String) async throws -> Data
    func delete(path: String) async throws

    // Das Profilbild liegt in einem eigenen Eimer: es gehoert zur Person, nicht zu einer Liste,
    // und wer eine Liste verlaesst, soll sein Gesicht nicht dort zuruecklassen.
    func uploadProfilePhoto(_ data: Data, userID: UUID) async throws -> String
    func downloadProfilePhoto(path: String) async throws -> Data
    func deleteProfilePhoto(path: String) async throws
}

nonisolated protocol ShoppingInviteService: Sendable {
    // Je Liste gilt hoechstens ein Code. Ein neuer zieht den alten zurueck -- sonst haette der
    // Eigentuemer eine Sammlung von Links, von denen er keinen mehr zuordnen kann.
    func createInvite(listID: UUID, role: RemoteShoppingRole) async throws -> ShoppingInvite
    func activeInvite(forList listID: UUID) async throws -> ShoppingInvite?
    // Aendert, was **kuenftige** Beitritte duerfen. Wer schon drin ist, behaelt seine Rolle --
    // die steht in der Mitgliederliste und nicht am Code.
    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws
    func revokeInvite(code: String) async throws
    func acceptInvite(code: String) async throws -> UUID
}

// Welche Art von Datensatz gemeint ist, wenn nur die Kennung reist. Die App nennt die Sache,
// nicht die Tabelle -- die Zuordnung steht in der Umsetzung.
nonisolated enum ShoppingRecordKind: Sendable {
    case lists
    case items
}

nonisolated protocol ShoppingSyncService: Sendable {
    func lists(changedSince: Date?) async throws -> [RemoteShoppingList]
    func items(inLists listIDs: [UUID], changedSince: Date?) async throws -> [RemoteShoppingItem]
    func upsert(lists: [RemoteShoppingList]) async throws
    func upsert(items: [RemoteShoppingItem]) async throws
    func members(ofList listID: UUID) async throws -> [RemoteShoppingMember]
    func members(ofLists listIDs: [UUID]) async throws -> [RemoteShoppingMember]
    func profiles(ids: [UUID]) async throws -> [RemoteProfile]
    func setMember(_ member: RemoteShoppingMember) async throws
    func removeMember(userID: UUID, fromList listID: UUID) async throws
    // Eigentum wechselt als **eine** Funktion: die Spalte an der Liste und die Rollen der beiden
    // Beteiligten muessen zusammen umspringen, sonst hat die Liste zwischendrin zwei
    // Eigentuemer oder keinen.
    func transferOwnership(ofList listID: UUID, to userID: UUID) async throws
    // Verlassen ist kein gewoehnliches Loeschen der eigenen Mitgliedszeile: die Richtlinie laesst
    // das gar nicht zu, und es haengt die Nachfolge daran. Beides regelt der Server.
    func leaveList(_ listID: UUID) async throws
    func upsertOwnProfile(_ profile: RemoteProfile) async throws
    // Ohne hinterlegtes Geraetetoken erreicht den Nutzer nichts, solange die App zu ist.
    func registerPushToken(_ token: RemotePushToken) async throws
    func forgetPushToken(_ token: String) async throws
    // Der Schalter je Liste steht an der eigenen Mitgliedszeile. Ueber eine eigene Funktion, weil
    // an `shopping_list_members` sonst nur ein Admin schreiben darf.
    func setNotifications(_ enabled: Bool, forList listID: UUID) async throws
    // Ein Grabstein braucht die alte Zeile nicht: gesetzt wird eine einzige Spalte. Das ist der
    // Unterschied, der das sofortige Hochladen ohne vorheriges Holen ueberhaupt erlaubt.
    func markDeleted(_ ids: [UUID], of kind: ShoppingRecordKind) async throws
}

// Solange kein Server hinterlegt ist, laeuft die App wie bisher weiter: jeder Aufruf sagt
// deutlich, dass es keinen gibt, statt still nichts zu tun -- ein stiller Rueckfall sieht wie ein
// gelungener Abgleich aus.
nonisolated struct UnconfiguredAccountService: AccountService {
    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func signUp(email: String, password: String) async throws -> SignUpOutcome {
        throw BackendError.notConfigured
    }

    func signInAnonymously() async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func upgradeToAccount(email: String, password: String) async throws {
        throw BackendError.notConfigured
    }

    func signIn(email: String, password: String) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func sendPasswordReset(email: String) async throws {
        throw BackendError.notConfigured
    }

    func updatePassword(_ newPassword: String) async throws {
        throw BackendError.notConfigured
    }

    func refresh(_ session: RemoteSession) async throws -> RemoteSession {
        throw BackendError.notConfigured
    }

    func signOut(_ session: RemoteSession) async throws {
        throw BackendError.notConfigured
    }

    func currentUser() async throws -> RemoteAccountUser {
        throw BackendError.notConfigured
    }

    func deleteAccount() async throws {
        throw BackendError.notConfigured
    }

    func accountExists(email: String) async throws -> Bool {
        throw BackendError.notConfigured
    }
}

nonisolated struct UnconfiguredEntitlementService: EntitlementService {
    func entitlement() async throws -> RemoteEntitlement { throw BackendError.notConfigured }
    func submit(signedTransaction: String) async throws -> RemoteSubscriptionState { throw BackendError.notConfigured }
    func seats() async throws -> [RemoteSeatStatus] { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredProfileService: ProfileService {
    func ownProfile() async throws -> RemoteProfile? { throw BackendError.notConfigured }
    func save(_ profile: RemoteProfile) async throws { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredShoppingImageService: ShoppingImageService {
    func upload(_ data: Data, listID: UUID, itemID: UUID) async throws -> String { throw BackendError.notConfigured }
    func download(path: String) async throws -> Data { throw BackendError.notConfigured }
    func delete(path: String) async throws { throw BackendError.notConfigured }
    func uploadProfilePhoto(_ data: Data, userID: UUID) async throws -> String { throw BackendError.notConfigured }
    func downloadProfilePhoto(path: String) async throws -> Data { throw BackendError.notConfigured }
    func deleteProfilePhoto(path: String) async throws { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredShoppingInviteService: ShoppingInviteService {
    func createInvite(listID: UUID, role: RemoteShoppingRole) async throws -> ShoppingInvite { throw BackendError.notConfigured }
    func activeInvite(forList listID: UUID) async throws -> ShoppingInvite? { throw BackendError.notConfigured }
    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws { throw BackendError.notConfigured }
    func revokeInvite(code: String) async throws { throw BackendError.notConfigured }
    func acceptInvite(code: String) async throws -> UUID { throw BackendError.notConfigured }
}

nonisolated struct UnconfiguredShoppingSyncService: ShoppingSyncService {
    func lists(changedSince: Date?) async throws -> [RemoteShoppingList] { throw BackendError.notConfigured }
    func items(inLists listIDs: [UUID], changedSince: Date?) async throws -> [RemoteShoppingItem] { throw BackendError.notConfigured }
    func upsert(lists: [RemoteShoppingList]) async throws { throw BackendError.notConfigured }
    func upsert(items: [RemoteShoppingItem]) async throws { throw BackendError.notConfigured }
    func members(ofList listID: UUID) async throws -> [RemoteShoppingMember] { throw BackendError.notConfigured }
    func members(ofLists listIDs: [UUID]) async throws -> [RemoteShoppingMember] { throw BackendError.notConfigured }
    func profiles(ids: [UUID]) async throws -> [RemoteProfile] { throw BackendError.notConfigured }
    func setMember(_ member: RemoteShoppingMember) async throws { throw BackendError.notConfigured }
    func removeMember(userID: UUID, fromList listID: UUID) async throws { throw BackendError.notConfigured }
    func transferOwnership(ofList listID: UUID, to userID: UUID) async throws { throw BackendError.notConfigured }
    func leaveList(_ listID: UUID) async throws { throw BackendError.notConfigured }
    func upsertOwnProfile(_ profile: RemoteProfile) async throws { throw BackendError.notConfigured }
    func registerPushToken(_ token: RemotePushToken) async throws { throw BackendError.notConfigured }
    func forgetPushToken(_ token: String) async throws { throw BackendError.notConfigured }
    func setNotifications(_ enabled: Bool, forList listID: UUID) async throws { throw BackendError.notConfigured }
    func markDeleted(_ ids: [UUID], of kind: ShoppingRecordKind) async throws { throw BackendError.notConfigured }
}
