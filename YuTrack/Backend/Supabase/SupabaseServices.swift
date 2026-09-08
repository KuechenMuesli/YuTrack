import Foundation

nonisolated struct SupabaseAccountService: AccountService {
    let transport: SupabaseTransport

    func signInWithApple(identityToken: String, nonce: String) async throws -> RemoteSession {
        let request = try transport.authRequest(
            path: "/token",
            query: [URLQueryItem(name: "grant_type", value: "id_token")],
            body: ["provider": "apple", "id_token": identityToken, "nonce": nonce]
        )
        let data = try await transport.send(request)
        return try transport.decode(SupabaseSessionRow.self, from: data).session()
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
        var query = [URLQueryItem(name: "select", value: "*")]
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

    func upsertOwnProfile(_ profile: RemoteProfile) async throws {
        try await upsert(rows: [SupabaseProfileRow(profile)], into: "profiles")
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
