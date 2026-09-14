import Foundation

nonisolated struct SupabaseAccountService: AccountService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession {
        let request = try transport.authRequest(
            path: "/token",
            query: [URLQueryItem(name: "grant_type", value: "id_token")],
            body: ["provider": "apple", "id_token": identityToken, "nonce": nonce]
        )
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSessionRow.self, from: data).session()
    }

    func signUp(email: String, password: String) async throws -> SignUpOutcome {
        let request = try transport.authRequest(
            path: "/signup",
            query: [URLQueryItem(name: "redirect_to", value: AuthCallback.redirectURL)],
            body: ["email": email, "password": password]
        )
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSignUpRow.self, from: data).outcome()
    }

    // GoTrue macht daraus ein Konto ohne Identitaet: `/signup` ohne Adresse und ohne Passwort.
    // Der Server muss es erlauben (`enable_anonymous_sign_ins`), sonst kommt eine 422 zurueck.
    func signInAnonymously() async throws -> RemoteSession {
        let request = try transport.authRequest(path: "/signup", body: [:])
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSessionRow.self, from: data).session()
    }

    // Aus dem Gastkonto ein echtes: dieselbe Zeile in `auth.users` bekommt Adresse und Passwort.
    // Die Nutzerkennung aendert sich dabei **nicht** -- deshalb bleibt alles erhalten, was an ihr
    // haengt. Ein neues Konto anzulegen und die Daten umzuhaengen waere der andere Weg gewesen und
    // haette jede Mitgliedschaft, jeden `created_by` und jeden Storage-Pfad mitziehen muessen.
    func upgradeToAccount(email: String, password: String) async throws {
        var request = try transport.authRequest(
            path: "/user",
            method: "PUT",
            body: ["email": email, "password": password]
        )
        request.setValue("Bearer \(try await sessions.accessToken())", forHTTPHeaderField: "Authorization")
        _ = try await transport.send(request)
    }

    func signIn(email: String, password: String) async throws -> RemoteSession {
        let request = try transport.authRequest(
            path: "/token",
            query: [URLQueryItem(name: "grant_type", value: "password")],
            body: ["email": email, "password": password]
        )
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSessionRow.self, from: data).session()
    }

    func sendPasswordReset(email: String) async throws {
        let request = try transport.authRequest(
            path: "/recover",
            query: [URLQueryItem(name: "redirect_to", value: AuthCallback.redirectURL)],
            body: ["email": email]
        )
        _ = try await transport.send(request)
    }

    func updatePassword(_ newPassword: String) async throws {
        var request = try transport.authRequest(path: "/user", body: ["password": newPassword])
        request.httpMethod = "PUT"
        request.setValue("Bearer \(try await sessions.accessToken())", forHTTPHeaderField: "Authorization")
        _ = try await transport.send(request)
    }

    func currentUser() async throws -> RemoteAccountUser {
        var request = try transport.authRequest(path: "/user", method: "GET")
        request.setValue("Bearer \(try await sessions.accessToken())", forHTTPHeaderField: "Authorization")
        let data = try await transport.send(request)
        return try transport.decode(SupabaseUserRow.self, from: data).user
    }

    // Der Aufrufer darf seine Zeile in `auth.users` nicht anruehren -- das Loeschen laeuft
    // deshalb als gespeicherte Funktion mit erhoehten Rechten, die ausschliesslich `auth.uid()`
    // entfernt.
    func deleteAccount() async throws {
        let request = try transport.rpcRequest(
            function: "delete_own_account",
            accessToken: try await sessions.accessToken(),
            arguments: [:]
        )
        _ = try await transport.send(request)
    }

    func accountExists(email: String) async throws -> Bool {
        let request = try transport.rpcRequest(
            function: "account_exists",
            accessToken: nil,
            arguments: ["check_email": email]
        )
        let data = try await transport.send(request)
        return try transport.decode(Bool.self, from: data)
    }

    func refresh(_ session: RemoteSession) async throws -> RemoteSession {
        let request = try transport.authRequest(
            path: "/token",
            query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
            body: ["refresh_token": session.refreshToken]
        )
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSessionRow.self, from: data).session()
    }

    func signOut(_ session: RemoteSession) async throws {
        var request = try transport.authRequest(path: "/logout", body: [:])
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        _ = try await transport.send(request)
    }
}

// Das Zugriffstoken haelt eine Stunde. Wer es einmal beim Start holt und danach nie wieder
// erneuert, bekommt mitten im Einkauf eine Abfuhr -- deshalb liegt die Sitzung hinter einem
// Anbieter, der sie bei Bedarf auffrischt.
nonisolated protocol SupabaseSessionProviding: Sendable {
    func accessToken() async throws -> String
    func currentUserID() async throws -> UUID
}

nonisolated struct SupabaseShoppingService: ShoppingSyncService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func lists(changedSince: Date?) async throws -> [RemoteShoppingList] {
        try await fetchLists(changedSince: changedSince, select: "*")
    }

    private func fetchLists(changedSince: Date?, select: String) async throws -> [RemoteShoppingList] {
        var query = [URLQueryItem(name: "select", value: select)]
        if let changedSince {
            query.append(URLQueryItem(name: "updated_at", value: "gt.\(SupabaseDate.string(from: changedSince))"))
        }

        let request = try transport.restRequest(
            table: "shopping_lists",
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseShoppingListRow].self, from: data).map(\.remote)
    }

    func items(inLists listIDs: [UUID], changedSince: Date?) async throws -> [RemoteShoppingItem] {
        guard !listIDs.isEmpty else { return [] }

        var query = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "list_id", value: "in.(\(listIDs.map(\.uuidString).joined(separator: ",")))")
        ]
        if let changedSince {
            query.append(URLQueryItem(name: "updated_at", value: "gt.\(SupabaseDate.string(from: changedSince))"))
        }

        let request = try transport.restRequest(
            table: "shopping_items",
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseShoppingItemRow].self, from: data).map(\.remote)
    }

    func upsert(lists: [RemoteShoppingList]) async throws {
        guard !lists.isEmpty else { return }
        try await upsert(rows: lists.map(SupabaseShoppingListRow.init), into: "shopping_lists")
    }

    func upsert(items: [RemoteShoppingItem]) async throws {
        guard !items.isEmpty else { return }
        try await upsert(rows: items.map(SupabaseShoppingItemRow.init), into: "shopping_items")
    }

    func members(ofList listID: UUID) async throws -> [RemoteShoppingMember] {
        let request = try transport.restRequest(
            table: "shopping_list_members",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "list_id", value: "eq.\(listID.uuidString)")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseMemberRow].self, from: data).map(\.remote)
    }

    func members(ofLists listIDs: [UUID]) async throws -> [RemoteShoppingMember] {
        guard !listIDs.isEmpty else { return [] }

        let request = try transport.restRequest(
            table: "shopping_list_members",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "list_id", value: "in.(\(listIDs.map(\.uuidString).joined(separator: ",")))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseMemberRow].self, from: data).map(\.remote)
    }

    // Sichtbar sind nur Profile von Leuten, mit denen man eine Liste teilt -- das entscheidet die
    // Richtlinie, nicht diese Abfrage. Wer nicht dazugehoert, faellt hier einfach heraus.
    func profiles(ids: [UUID]) async throws -> [RemoteProfile] {
        guard !ids.isEmpty else { return [] }

        let request = try transport.restRequest(
            table: "profiles",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "id", value: "in.(\(ids.map(\.uuidString).joined(separator: ",")))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseProfileRow].self, from: data).map(\.remote)
    }

    func setMember(_ member: RemoteShoppingMember) async throws {
        try await upsert(rows: [SupabaseMemberRow(member)], into: "shopping_list_members")
    }

    func removeMember(userID: UUID, fromList listID: UUID) async throws {
        let request = try transport.restRequest(
            table: "shopping_list_members",
            method: "DELETE",
            query: [
                URLQueryItem(name: "list_id", value: "eq.\(listID.uuidString)"),
                URLQueryItem(name: "user_id", value: "eq.\(userID.uuidString)")
            ],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal
        )
        _ = try await transport.send(request)
    }

    // Die Antwort ist der Eigentuemer, wie er danach in der Zeile steht -- nachgesehen und nicht
    // geglaubt. Ohne diese Pruefung waere ein Aufruf, der nichts bewirkt, von einem gelungenen
    // nicht zu unterscheiden.
    func transferOwnership(ofList listID: UUID, to userID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "transfer_shopping_list_ownership",
            accessToken: try await sessions.accessToken(),
            arguments: [
                "target_list": listID.uuidString,
                "new_owner": userID.uuidString
            ]
        )
        let data = try await transport.send(request)
        let resulting = try transport.decode(UUID?.self, from: data)

        guard resulting == userID else {
            throw BackendError.server(
                status: 200,
                message: String(localized: "Der Server hat die Übergabe nicht ausgeführt.")
            )
        }
    }

    func leaveList(_ listID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "leave_shopping_list",
            accessToken: try await sessions.accessToken(),
            arguments: ["target_list": listID.uuidString]
        )
        let data = try await transport.send(request)
        guard try transport.decode(Bool.self, from: data) else {
            throw BackendError.server(
                status: 200,
                message: String(localized: "Der Server hat das Verlassen nicht ausgeführt.")
            )
        }
    }

    func upsertOwnProfile(_ profile: RemoteProfile) async throws {
        try await upsert(rows: [SupabaseProfileRow(profile)], into: "profiles")
    }

    // Ueber eine Funktion und nicht als Upsert: dasselbe Geraetetoken kann das Konto wechseln,
    // und die alte Zeile gehoert dann noch dem vorigen -- eine gewoehnliche Richtlinie liesse das
    // Ueberschreiben nicht zu.
    func registerPushToken(_ token: RemotePushToken) async throws {
        let request = try transport.rpcRequest(
            function: "register_push_token",
            accessToken: try await sessions.accessToken(),
            arguments: [
                "device_token": token.token,
                "apns_environment": token.environment,
                "device_locale": token.locale,
                "shopping_enabled": token.shoppingItemsEnabled,
                "mentions_enabled": token.mentionsEnabled
            ]
        )
        _ = try await transport.send(request)
    }

    func forgetPushToken(_ token: String) async throws {
        let request = try transport.rpcRequest(
            function: "forget_push_token",
            accessToken: try await sessions.accessToken(),
            arguments: ["device_token": token]
        )
        _ = try await transport.send(request)
    }

    func setNotifications(_ enabled: Bool, forList listID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "set_shopping_list_notifications",
            accessToken: try await sessions.accessToken(),
            arguments: [
                "target_list": listID.uuidString,
                "enabled": enabled
            ]
        )
        _ = try await transport.send(request)
    }

    func markDeleted(_ ids: [UUID], of kind: ShoppingRecordKind) async throws {
        let table = kind == .lists ? "shopping_lists" : "shopping_items"
        try await transport.markDeleted(ids, in: table, accessToken: try await sessions.accessToken())
    }

    private func upsert<Row: Encodable>(rows: [Row], into table: String) async throws {
        let body = try SupabaseDate.encoder().encode(rows)
        let request = try transport.restRequest(
            table: table,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .upsert,
            body: body
        )
        _ = try await transport.send(request)
    }
}

nonisolated struct SupabaseEntitlementService: EntitlementService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    private struct Row: Decodable {
        var enforced: Bool
        var is_pro: Bool
        // Optional, damit eine App, die neuer ist als ihr Server, nicht am Dekodieren scheitert.
        var has_subscription: Bool?
    }

    func entitlement() async throws -> RemoteEntitlement {
        let request = try transport.rpcRequest(
            function: "own_entitlement",
            accessToken: try await sessions.accessToken(),
            arguments: [:]
        )
        let data = try await transport.send(request)
        guard let row = try transport.decode([Row].self, from: data).first else {
            return .unrestricted
        }
        return RemoteEntitlement(
            isEnforced: row.enforced,
            isPro: row.is_pro,
            hasSubscription: row.has_subscription ?? row.is_pro
        )
    }

    private struct SubmittedRow: Decodable {
        var status: String
        var product_id: String
        var expires_at: Date?
    }

    func submit(signedTransaction: String) async throws -> RemoteSubscriptionState {
        let request = try transport.functionRequest(
            name: "app-store",
            path: "/transactions",
            accessToken: try await sessions.accessToken(),
            body: ["signedTransaction": signedTransaction]
        )
        let data = try await transport.send(request)
        let row = try transport.decode(SubmittedRow.self, from: data)
        return RemoteSubscriptionState(
            isActive: row.status == "active" || row.status == "grace",
            productID: row.product_id,
            expiresAt: row.expires_at
        )
    }

    private struct SeatRow: Decodable {
        var kind: RemoteSeatStatus.Kind
        var id: UUID
        var pro_members: Int
        var taken: Int
        var capacity: Int
    }

    func seats() async throws -> [RemoteSeatStatus] {
        let request = try transport.rpcRequest(
            function: "own_seats",
            accessToken: try await sessions.accessToken(),
            arguments: [:]
        )
        let data = try await transport.send(request)
        return try transport.decode([SeatRow].self, from: data).map {
            RemoteSeatStatus(kind: $0.kind, id: $0.id, proMembers: $0.pro_members, taken: $0.taken, capacity: $0.capacity)
        }
    }
}

nonisolated struct SupabaseProfileService: ProfileService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func ownProfile() async throws -> RemoteProfile? {
        let userID = try await sessions.currentUserID()
        let request = try transport.restRequest(
            table: "profiles",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "id", value: "eq.\(userID.uuidString)")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseProfileRow].self, from: data).first?.remote
    }

    func save(_ profile: RemoteProfile) async throws {
        let body = try SupabaseDate.encoder().encode([SupabaseProfileRow(profile)])
        let request = try transport.restRequest(
            table: "profiles",
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .upsert,
            body: body
        )
        _ = try await transport.send(request)
    }
}

nonisolated struct SupabaseInviteService: ShoppingInviteService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    // Der Code entsteht im Server: bei sechs Ziffern ist ein Zusammenstoss moeglich, und nur er
    // sieht, welche gerade vergeben sind. Zurueck kommt der vergebene Code.
    func createInvite(listID: UUID, role: RemoteShoppingRole) async throws -> ShoppingInvite {
        let request = try transport.rpcRequest(
            function: "create_shopping_invite",
            accessToken: try await sessions.accessToken(),
            arguments: [
                "target_list": listID.uuidString,
                "invite_role": role.rawValue
            ]
        )
        let code = try transport.decode(String.self, from: try await transport.send(request))

        return ShoppingInvite(
            code: code,
            listID: listID,
            role: role,
            expiresAt: Date().addingTimeInterval(7 * 24 * 3600)
        )
    }

    func activeInvite(forList listID: UUID) async throws -> ShoppingInvite? {
        let request = try transport.restRequest(
            table: "shopping_list_invites",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "code,list_id,role,expires_at"),
                URLQueryItem(name: "list_id", value: "eq.\(listID.uuidString.lowercased())"),
                URLQueryItem(name: "revoked_at", value: "is.null"),
                URLQueryItem(name: "expires_at", value: "gt.\(SupabaseDate.string(from: Date()))"),
                URLQueryItem(name: "order", value: "created_at.desc"),
                URLQueryItem(name: "limit", value: "1")
            ],
            accessToken: try await sessions.accessToken()
        )
        let rows = try transport.decode([SupabaseInviteRow].self, from: try await transport.send(request))
        return rows.first?.remote
    }

    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["role": role.rawValue])
        let request = try transport.restRequest(
            table: "shopping_list_invites",
            method: "PATCH",
            query: [URLQueryItem(name: "code", value: "eq.\(code)")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    // Zurueckgezogen, nicht geloescht: der Code bleibt vergeben, bis er ablaeuft, und kann bis
    // dahin nicht versehentlich noch einmal an eine andere Liste gehen.
    func revokeInvite(code: String) async throws {
        let body = try SupabaseDate.encoder().encode(["revoked_at": Date()])
        let request = try transport.restRequest(
            table: "shopping_list_invites",
            method: "PATCH",
            query: [URLQueryItem(name: "code", value: "eq.\(code)")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    // Ein ungueltiger Code kommt als `null` zurueck und nicht als Fehler: eine Ausnahme im Server
    // machte die Transaktion rueckgaengig, samt dem gerade gezaehlten Fehlversuch. Die Bremse
    // gegen Raten haette dann nie gebremst.
    func acceptInvite(code: String) async throws -> UUID {
        let request = try transport.rpcRequest(
            function: "accept_shopping_invite",
            accessToken: try await sessions.accessToken(),
            arguments: ["invite_code": code]
        )
        let data = try await transport.send(request)
        guard let listID = try transport.decode(UUID?.self, from: data) else {
            throw BackendError.forbidden(String(localized: "Diesen Code gibt es nicht oder er gilt nicht mehr."))
        }
        return listID
    }

}


nonisolated struct SupabaseImageService: ShoppingImageService {
    static let bucket = "shopping-item-images"

    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    // Der Pfad traegt die Liste voran, damit die Berechtigung im Namen steht: die Richtlinien in
    // Storage lesen den ersten Abschnitt und fragen dieselbe Funktion wie ueberall sonst.
    static func path(listID: UUID, itemID: UUID) -> String {
        "\(listID.uuidString)/\(itemID.uuidString).jpg"
    }

    func upload(_ data: Data, listID: UUID, itemID: UUID) async throws -> String {
        let path = Self.path(listID: listID, itemID: itemID)
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            contentType: "image/jpeg",
            body: data
        )
        _ = try await transport.send(request)
        return path
    }

    func download(path: String) async throws -> Data {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "GET",
            accessToken: try await sessions.accessToken()
        )
        return try await transport.send(request)
    }

    func delete(path: String) async throws {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "DELETE",
            accessToken: try await sessions.accessToken()
        )
        _ = try await transport.send(request)
    }

    static let profileBucket = "profile-photos"

    func uploadProfilePhoto(_ data: Data, userID: UUID) async throws -> String {
        // Klein geschrieben: die Richtlinie vergleicht als `uuid`, aber der Pfad soll auch beim
        // Nachsehen im Dashboard zur Nutzerkennung passen.
        let path = "\(userID.uuidString.lowercased())/avatar.jpg"
        let request = try transport.storageRequest(
            bucket: Self.profileBucket,
            objectPath: path,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            contentType: "image/jpeg",
            body: data
        )
        _ = try await transport.send(request)
        return path
    }

    func downloadProfilePhoto(path: String) async throws -> Data {
        let request = try transport.storageRequest(
            bucket: Self.profileBucket,
            objectPath: path,
            method: "GET",
            accessToken: try await sessions.accessToken()
        )
        return try await transport.send(request)
    }

    func deleteProfilePhoto(path: String) async throws {
        let request = try transport.storageRequest(
            bucket: Self.profileBucket,
            objectPath: path,
            method: "DELETE",
            accessToken: try await sessions.accessToken()
        )
        _ = try await transport.send(request)
    }
}
