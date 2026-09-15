import Foundation

nonisolated struct SupabaseCommunityLayoutRow: Decodable, Sendable {
    struct Author: Decodable, Sendable {
        var display_name: String?
    }

    var id: UUID
    var author_id: UUID
    var name: String
    var category_names: [String]
    var like_count: Int
    var created_at: Date
    var profiles: Author?

    func remote(isLiked: Bool) -> RemoteCommunityLayout {
        RemoteCommunityLayout(
            id: id,
            authorID: author_id,
            authorName: profiles?.display_name,
            name: name,
            categoryNames: category_names,
            likeCount: like_count,
            isLiked: isLiked,
            createdAt: created_at
        )
    }
}

private struct SupabaseCommunityLikeRow: Decodable, Sendable {
    var layout_id: UUID
}

nonisolated struct SupabaseCommunityLayoutService: CommunityLayoutService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    private static let table = "community_layouts"
    private static let likesTable = "community_layout_likes"
    // Der Name des Autors kommt ueber den Fremdschluessel auf `profiles` in derselben Abfrage
    // mit -- eine zweite Runde je Zeile waere bei einer Liste, die gescrollt wird, eine Runde
    // je Zeile zu viel.
    private static let selection = "id,author_id,name,category_names,like_count,created_at,profiles(display_name)"

    func layouts(
        sort: CommunityLayoutSort,
        search: String,
        limit: Int,
        offset: Int
    ) async throws -> [RemoteCommunityLayout] {
        var query = [
            URLQueryItem(name: "select", value: Self.selection),
            URLQueryItem(name: "order", value: Self.order(for: sort)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        if let filter = Self.searchFilter(search) {
            query.append(filter)
        }

        let request = try transport.restRequest(
            table: Self.table,
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let rows = try transport.decode([SupabaseCommunityLayoutRow].self, from: try await transport.send(request))
        let liked = try await likedIDs(among: rows.map(\.id))
        return rows.map { $0.remote(isLiked: liked.contains($0.id)) }
    }

    func layout(id: UUID) async throws -> RemoteCommunityLayout? {
        let request = try transport.restRequest(
            table: Self.table,
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: Self.selection),
                URLQueryItem(name: "id", value: "eq.\(id.uuidString.lowercased())"),
                URLQueryItem(name: "limit", value: "1")
            ],
            accessToken: try await sessions.accessToken()
        )
        let rows = try transport.decode([SupabaseCommunityLayoutRow].self, from: try await transport.send(request))
        guard let row = rows.first else { return nil }
        let liked = try await likedIDs(among: [row.id])
        return row.remote(isLiked: liked.contains(row.id))
    }

    func publish(id: UUID, name: String, categoryNames: [String]) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "id": id.uuidString.lowercased(),
            "author_id": try await sessions.currentUserID().uuidString.lowercased(),
            "name": name,
            "category_names": categoryNames
        ])
        let request = try transport.restRequest(
            table: Self.table,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    func update(id: UUID, name: String, categoryNames: [String]) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "category_names": categoryNames
        ])
        let request = try transport.restRequest(
            table: Self.table,
            method: "PATCH",
            query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString.lowercased())")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    func withdraw(id: UUID) async throws {
        let request = try transport.restRequest(
            table: Self.table,
            method: "DELETE",
            query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString.lowercased())")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal
        )
        _ = try await transport.send(request)
    }

    func report(layoutID: UUID, reason: String) async throws {
        let userID = try await sessions.currentUserID().uuidString.lowercased()
        let body = try JSONSerialization.data(withJSONObject: [[
            "layout_id": layoutID.uuidString.lowercased(),
            "reporter_id": userID,
            "reason": reason
        ]])
        let request = try transport.restRequest(
            table: "community_layout_reports",
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .upsert,
            body: body
        )
        _ = try await transport.send(request)
    }

    func block(authorID: UUID) async throws {
        let userID = try await sessions.currentUserID().uuidString.lowercased()
        let body = try JSONSerialization.data(withJSONObject: [[
            "user_id": userID,
            "blocked_user_id": authorID.uuidString.lowercased()
        ]])
        let request = try transport.restRequest(
            table: "community_blocks",
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .upsert,
            body: body
        )
        _ = try await transport.send(request)
    }

    func setLiked(_ isLiked: Bool, layoutID: UUID) async throws {
        let userID = try await sessions.currentUserID().uuidString.lowercased()
        let layout = layoutID.uuidString.lowercased()

        guard isLiked else {
            let request = try transport.restRequest(
                table: Self.likesTable,
                method: "DELETE",
                query: [
                    URLQueryItem(name: "layout_id", value: "eq.\(layout)"),
                    URLQueryItem(name: "user_id", value: "eq.\(userID)")
                ],
                accessToken: try await sessions.accessToken(),
                prefer: .minimal
            )
            _ = try await transport.send(request)
            return
        }

        // Als Upsert, damit ein zweites Antippen nicht am Primaerschluessel scheitert: die Zeile
        // ist das Like, ein doppeltes ist keins mehr.
        let body = try JSONSerialization.data(withJSONObject: [["layout_id": layout, "user_id": userID]])
        let request = try transport.restRequest(
            table: Self.likesTable,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            prefer: .upsert,
            body: body
        )
        _ = try await transport.send(request)
    }

    // Welche davon man selbst mag, steht in einer eigenen Abfrage: die Zahl an der Zeile ist die
    // Summe aller, und fremde Likes gehen niemanden etwas an -- die Richtlinie gibt hier ohnehin
    // nur die eigenen heraus.
    private func likedIDs(among ids: [UUID]) async throws -> Set<UUID> {
        guard !ids.isEmpty else { return [] }

        let list = ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
        let request = try transport.restRequest(
            table: Self.likesTable,
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "layout_id"),
                URLQueryItem(name: "layout_id", value: "in.(\(list))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let rows = try transport.decode([SupabaseCommunityLikeRow].self, from: try await transport.send(request))
        return Set(rows.map(\.layout_id))
    }

    private static func order(for sort: CommunityLayoutSort) -> String {
        switch sort {
        // Der zweite Schluessel ist kein Beiwerk: ohne ihn wechselt die Reihenfolge aller Layouts
        // mit gleicher Zahl -- und am Anfang haben alle die Zahl null.
        case .popular: "like_count.desc,created_at.desc"
        case .newest: "created_at.desc"
        case .oldest: "created_at.asc"
        }
    }

    static func searchFilter(_ term: String) -> URLQueryItem? {
        guard let value = CommunityLayoutSearchFilter.value(for: term) else { return nil }
        return URLQueryItem(name: "name", value: value)
    }
}

// PostgREST setzt bei `ilike` den Stern in ein Prozent um -- aber **nicht** in einem Wert in
// Anfuehrungszeichen: dort steht der Stern fuer sich selbst, und die Suche fand nur Namen, die
// wirklich einen Stern enthalten. Deshalb ohne Anfuehrungszeichen, und stattdessen faellt vorher
// heraus, was PostgREST als Struktur liest (Komma, Klammern, Anfuehrungszeichen, Rueckstrich)
// oder das Muster selbst veraendern wuerde (Stern, Prozent). Rein und deshalb isoliert pruefbar.
nonisolated enum CommunityLayoutSearchFilter {
    private static let removed: Set<Character> = [",", "(", ")", "\"", "\\", "*", "%"]

    static func value(for term: String) -> String? {
        let cleaned = String(term.filter { !removed.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return "ilike.*\(cleaned)*"
    }
}
