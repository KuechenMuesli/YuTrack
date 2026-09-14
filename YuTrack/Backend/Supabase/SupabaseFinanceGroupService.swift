import Foundation

// Die Spaltennamen der Gruppentabellen. Jede Zeile kodiert ihre leeren Felder von Hand als
// `null`, `updated_at` fehlt absichtlich -- das setzt der Server.
nonisolated struct SupabaseFinanceGroupRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroup) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        emoji = value.emoji
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroup {
        RemoteFinanceGroup(
            id: id, ownerID: owner_id, name: name, emoji: emoji, createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupTransactionRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(created_by, forKey: .created_by)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(pot_amount, forKey: .pot_amount)
        try container.encode(date, forKey: .date)
        try container.encode(category, forKey: .category)
        try container.encode(notes, forKey: .notes)
        try container.encode(mentioned_user_ids, forKey: .mentioned_user_ids)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var group_id: UUID
    var created_by: UUID?
    var kind: String
    var title: String
    var amount: Double
    var pot_amount: Double
    var date: Date
    var category: String
    var notes: String
    var mentioned_user_ids: [UUID]?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroupTransaction) {
        id = value.id
        group_id = value.groupID
        created_by = value.createdBy
        kind = value.kind.rawValue
        title = value.title
        amount = value.amount
        pot_amount = value.potAmount
        date = value.date
        category = value.category
        notes = value.notes
        mentioned_user_ids = value.mentionedUserIDs
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroupTransaction {
        RemoteFinanceGroupTransaction(
            id: id, groupID: group_id, createdBy: created_by,
            kind: FinanceGroupTransactionKind(rawValue: kind) ?? .expense,
            title: title, amount: amount, potAmount: pot_amount, date: date,
            category: category, notes: notes, mentionedUserIDs: mentioned_user_ids ?? [],
            createdAt: created_at, updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupShareRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(transaction_id, forKey: .transaction_id)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(user_id, forKey: .user_id)
        try container.encode(amount, forKey: .amount)
        try container.encode(created_by, forKey: .created_by)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var transaction_id: UUID
    var group_id: UUID
    var user_id: UUID
    var amount: Double
    var created_by: UUID?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroupShare) {
        id = value.id
        transaction_id = value.transactionID
        group_id = value.groupID
        user_id = value.userID
        amount = value.amount
        created_by = value.createdBy
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroupShare {
        RemoteFinanceGroupShare(
            id: id, transactionID: transaction_id, groupID: group_id, userID: user_id,
            amount: amount, createdBy: created_by, createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupMemberRow: Codable, Sendable {
    var group_id: UUID
    var user_id: UUID
    var role: String
    var joined_at: Date?
    var notify_mentions: Bool?

    init(_ member: RemoteFinanceGroupMember) {
        group_id = member.groupID
        user_id = member.userID
        role = member.role.rawValue
        joined_at = nil
        notify_mentions = nil
    }

    // `joined_at` setzt der Server beim Anlegen; beim Aendern einer Rolle darf es nicht mit.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(user_id, forKey: .user_id)
        try container.encode(role, forKey: .role)
    }

    // Eine unbekannte Rolle faellt nach unten durch, nie nach oben.
    var remote: RemoteFinanceGroupMember {
        RemoteFinanceGroupMember(
            groupID: group_id, userID: user_id,
            role: RemoteShoppingRole(rawValue: role) ?? .viewer,
            joinedAt: joined_at ?? Date.distantPast,
            notifiesMentions: notify_mentions ?? true
        )
    }
}

nonisolated struct SupabaseFinanceGroupInviteRow: Codable, Sendable {
    var code: String
    var group_id: UUID
    var role: String?
    var expires_at: Date

    var remote: FinanceGroupInvite {
        FinanceGroupInvite(
            code: code, groupID: group_id,
            role: role.flatMap(RemoteShoppingRole.init(rawValue:)) ?? .editor,
            expiresAt: expires_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupCategoryRuleRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(group_category, forKey: .group_category)
        try container.encode(own_category, forKey: .own_category)
        try container.encode(is_automatic, forKey: .is_automatic)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var group_id: UUID
    var group_category: String
    var own_category: String
    var is_automatic: Bool?
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroupCategoryRule) {
        id = value.id
        owner_id = value.ownerID
        group_id = value.groupID
        group_category = value.groupCategory
        own_category = value.ownCategory
        is_automatic = value.isAutomatic
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroupCategoryRule {
        RemoteFinanceGroupCategoryRule(
            id: id, ownerID: owner_id, groupID: group_id, groupCategory: group_category,
            ownCategory: own_category, isAutomatic: is_automatic ?? false,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupCategoryRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var group_id: UUID
    var name: String
    var emoji: String
    var sort_order: Int
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroupCategory) {
        id = value.id
        group_id = value.groupID
        name = value.name
        emoji = value.emoji
        sort_order = value.sortOrder
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroupCategory {
        RemoteFinanceGroupCategory(
            id: id, groupID: group_id, name: name, emoji: emoji, sortOrder: sort_order,
            createdAt: created_at, updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupAttachmentRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(transaction_id, forKey: .transaction_id)
        try container.encode(group_id, forKey: .group_id)
        try container.encode(created_by, forKey: .created_by)
        try container.encode(file_name, forKey: .file_name)
        try container.encode(type_identifier, forKey: .type_identifier)
        try container.encode(storage_path, forKey: .storage_path)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var transaction_id: UUID
    var group_id: UUID
    var created_by: UUID?
    var file_name: String
    var type_identifier: String
    var storage_path: String?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceGroupAttachment) {
        id = value.id
        transaction_id = value.transactionID
        group_id = value.groupID
        created_by = value.createdBy
        file_name = value.fileName
        type_identifier = value.typeIdentifier
        storage_path = value.storagePath
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceGroupAttachment {
        RemoteFinanceGroupAttachment(
            id: id, transactionID: transaction_id, groupID: group_id, createdBy: created_by,
            fileName: file_name, typeIdentifier: type_identifier, storagePath: storage_path,
            createdAt: created_at, updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceGroupService: FinanceGroupService {
    static let attachmentBucket = "finance-group-attachments"

    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func groups(changedSince: Date?) async throws -> [RemoteFinanceGroup] {
        try await fetch(SupabaseFinanceGroupRow.self, from: "finance_groups", groups: nil, changedSince: changedSince).map(\.remote)
    }

    func transactions(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupTransaction] {
        guard !groupIDs.isEmpty else { return [] }
        return try await fetch(SupabaseFinanceGroupTransactionRow.self, from: "finance_group_transactions", groups: groupIDs, changedSince: changedSince).map(\.remote)
    }

    func shares(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupShare] {
        guard !groupIDs.isEmpty else { return [] }
        return try await fetch(SupabaseFinanceGroupShareRow.self, from: "finance_group_shares", groups: groupIDs, changedSince: changedSince).map(\.remote)
    }

    func members(ofGroups groupIDs: [UUID]) async throws -> [RemoteFinanceGroupMember] {
        guard !groupIDs.isEmpty else { return [] }
        return try await fetch(SupabaseFinanceGroupMemberRow.self, from: "finance_group_members", groups: groupIDs, changedSince: nil).map(\.remote)
    }

    func categoryRules(changedSince: Date?) async throws -> [RemoteFinanceGroupCategoryRule] {
        try await fetch(SupabaseFinanceGroupCategoryRuleRow.self, from: "finance_group_category_rules", groups: nil, changedSince: changedSince).map(\.remote)
    }

    func upsert(categoryRules: [RemoteFinanceGroupCategoryRule]) async throws {
        try await upsert(categoryRules.map(SupabaseFinanceGroupCategoryRuleRow.init), into: "finance_group_category_rules")
    }

    func categories(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupCategory] {
        guard !groupIDs.isEmpty else { return [] }
        return try await fetch(SupabaseFinanceGroupCategoryRow.self, from: "finance_group_categories", groups: groupIDs, changedSince: changedSince).map(\.remote)
    }

    func attachments(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupAttachment] {
        guard !groupIDs.isEmpty else { return [] }
        return try await fetch(SupabaseFinanceGroupAttachmentRow.self, from: "finance_group_attachments", groups: groupIDs, changedSince: changedSince).map(\.remote)
    }

    func upsert(categories: [RemoteFinanceGroupCategory]) async throws {
        try await upsert(categories.map(SupabaseFinanceGroupCategoryRow.init), into: "finance_group_categories")
    }

    func upsert(attachments: [RemoteFinanceGroupAttachment]) async throws {
        try await upsert(attachments.map(SupabaseFinanceGroupAttachmentRow.init), into: "finance_group_attachments")
    }

    // Der Pfad traegt die Gruppe voran, damit die Berechtigung im Namen steht -- wie bei den
    // Artikelbildern, die unter ihrer Liste liegen. Klein geschrieben, siehe `SupabaseFinanceService`.
    func uploadAttachment(_ data: Data, groupID: UUID, attachmentID: UUID) async throws -> String {
        let path = "\(groupID.uuidString.lowercased())/\(attachmentID.uuidString.lowercased())"
        let request = try transport.storageRequest(
            bucket: Self.attachmentBucket,
            objectPath: path,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            contentType: "application/octet-stream",
            body: data
        )
        _ = try await transport.send(request)
        return path
    }

    func downloadAttachment(path: String) async throws -> Data {
        let request = try transport.storageRequest(
            bucket: Self.attachmentBucket,
            objectPath: path,
            method: "GET",
            accessToken: try await sessions.accessToken()
        )
        return try await transport.send(request)
    }

    func deleteAttachment(path: String) async throws {
        let request = try transport.storageRequest(
            bucket: Self.attachmentBucket,
            objectPath: path,
            method: "DELETE",
            accessToken: try await sessions.accessToken()
        )
        _ = try await transport.send(request)
    }

    func upsert(groups: [RemoteFinanceGroup]) async throws {
        try await upsert(groups.map(SupabaseFinanceGroupRow.init), into: "finance_groups")
    }

    func upsert(transactions: [RemoteFinanceGroupTransaction]) async throws {
        try await upsert(transactions.map(SupabaseFinanceGroupTransactionRow.init), into: "finance_group_transactions")
    }

    func upsert(shares: [RemoteFinanceGroupShare]) async throws {
        try await upsert(shares.map(SupabaseFinanceGroupShareRow.init), into: "finance_group_shares")
    }

    func markDeleted(_ ids: [UUID], of kind: FinanceGroupRecordKind) async throws {
        try await transport.markDeleted(ids, in: Self.table(for: kind), accessToken: try await sessions.accessToken())
    }

    func stamps(of kind: FinanceGroupRecordKind, since: Date) async throws -> [RemoteRowStamp] {
        let request = try transport.restRequest(
            table: Self.table(for: kind),
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "id,updated_at"),
                URLQueryItem(name: "updated_at", value: "gte.\(SupabaseDate.string(from: since))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseRowStampRow].self, from: data).map(\.remote)
    }

    func createInvite(groupID: UUID, role: RemoteShoppingRole) async throws -> FinanceGroupInvite {
        let request = try transport.rpcRequest(
            function: "create_finance_group_invite",
            accessToken: try await sessions.accessToken(),
            arguments: ["target_group": groupID.uuidString, "invite_role": role.rawValue]
        )
        let code = try transport.decode(String.self, from: try await transport.send(request))
        return FinanceGroupInvite(code: code, groupID: groupID, role: role, expiresAt: Date().addingTimeInterval(7 * 24 * 3600))
    }

    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["role": role.rawValue])
        let request = try transport.restRequest(
            table: "finance_group_invites",
            method: "PATCH",
            query: [URLQueryItem(name: "code", value: "eq.\(code)")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    func setMember(_ member: RemoteFinanceGroupMember) async throws {
        try await upsert([SupabaseFinanceGroupMemberRow(member)], into: "finance_group_members")
    }

    func setNotifications(_ enabled: Bool, forGroup groupID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "set_finance_group_notifications",
            accessToken: try await sessions.accessToken(),
            arguments: [
                "target_group": groupID.uuidString,
                "enabled": enabled
            ]
        )
        _ = try await transport.send(request)
    }

    func removeMember(userID: UUID, fromGroup groupID: UUID) async throws {
        let request = try transport.restRequest(
            table: "finance_group_members",
            method: "DELETE",
            query: [
                URLQueryItem(name: "group_id", value: "eq.\(groupID.uuidString.lowercased())"),
                URLQueryItem(name: "user_id", value: "eq.\(userID.uuidString.lowercased())")
            ],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal
        )
        _ = try await transport.send(request)
    }

    func transferOwnership(ofGroup groupID: UUID, to userID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "transfer_finance_group_ownership",
            accessToken: try await sessions.accessToken(),
            arguments: ["target_group": groupID.uuidString, "new_owner": userID.uuidString]
        )
        let data = try await transport.send(request)
        guard try transport.decode(UUID?.self, from: data) == userID else {
            throw BackendError.server(status: 200, message: String(localized: "Der Server hat die Übergabe nicht ausgeführt."))
        }
    }

    func activeInvite(forGroup groupID: UUID) async throws -> FinanceGroupInvite? {
        let request = try transport.restRequest(
            table: "finance_group_invites",
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "code,group_id,role,expires_at"),
                URLQueryItem(name: "group_id", value: "eq.\(groupID.uuidString.lowercased())"),
                URLQueryItem(name: "revoked_at", value: "is.null"),
                URLQueryItem(name: "expires_at", value: "gt.\(SupabaseDate.string(from: Date()))"),
                URLQueryItem(name: "order", value: "created_at.desc"),
                URLQueryItem(name: "limit", value: "1")
            ],
            accessToken: try await sessions.accessToken()
        )
        let rows = try transport.decode([SupabaseFinanceGroupInviteRow].self, from: try await transport.send(request))
        return rows.first?.remote
    }

    func revokeInvite(code: String) async throws {
        let body = try SupabaseDate.encoder().encode(["revoked_at": Date()])
        let request = try transport.restRequest(
            table: "finance_group_invites",
            method: "PATCH",
            query: [URLQueryItem(name: "code", value: "eq.\(code)")],
            accessToken: try await sessions.accessToken(),
            prefer: .minimal,
            body: body
        )
        _ = try await transport.send(request)
    }

    // Ein ungueltiger Code kommt als `null` zurueck, nicht als Fehler -- dieselbe Ueberlegung wie
    // bei den Listen: eine Ausnahme naehme den gezaehlten Fehlversuch mit zurueck.
    func acceptInvite(code: String) async throws -> UUID {
        let request = try transport.rpcRequest(
            function: "accept_finance_group_invite",
            accessToken: try await sessions.accessToken(),
            arguments: ["invite_code": code]
        )
        let data = try await transport.send(request)
        guard let groupID = try transport.decode(UUID?.self, from: data) else {
            throw BackendError.forbidden(String(localized: "Diesen Code gibt es nicht oder er gilt nicht mehr."))
        }
        return groupID
    }

    func leaveGroup(_ groupID: UUID) async throws {
        let request = try transport.rpcRequest(
            function: "leave_finance_group",
            accessToken: try await sessions.accessToken(),
            arguments: ["target_group": groupID.uuidString]
        )
        let data = try await transport.send(request)
        guard try transport.decode(Bool.self, from: data) else {
            throw BackendError.server(status: 200, message: String(localized: "Der Server hat das Verlassen nicht ausgeführt."))
        }
    }

    private static func table(for kind: FinanceGroupRecordKind) -> String {
        switch kind {
        case .groups: "finance_groups"
        case .transactions: "finance_group_transactions"
        case .shares: "finance_group_shares"
        case .categoryRules: "finance_group_category_rules"
        case .categories: "finance_group_categories"
        case .attachments: "finance_group_attachments"
        }
    }

    private func fetch<Row: Decodable>(_ type: Row.Type, from table: String, groups: [UUID]?, changedSince: Date?) async throws -> [Row] {
        var query = [URLQueryItem(name: "select", value: "*")]
        if let groups {
            query.append(URLQueryItem(name: "group_id", value: "in.(\(groups.map { $0.uuidString.lowercased() }.joined(separator: ",")))"))
        }
        if let changedSince {
            query.append(URLQueryItem(name: "updated_at", value: "gt.\(SupabaseDate.string(from: changedSince))"))
        }
        let request = try transport.restRequest(
            table: table,
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([Row].self, from: data)
    }

    private func upsert<Row: Encodable>(_ rows: [Row], into table: String) async throws {
        guard !rows.isEmpty else { return }
        for chunk in stride(from: 0, to: rows.count, by: 100).map({ Array(rows[$0..<min($0 + 100, rows.count)]) }) {
            let body = try SupabaseDate.encoder().encode(chunk)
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
}
