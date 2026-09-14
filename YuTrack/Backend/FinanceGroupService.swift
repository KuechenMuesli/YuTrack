import Foundation

// Die Uebertragungsform der geteilten Finanzen -- eigene Typen, nicht die `@Model`-Klassen, wie
// ueberall im Abgleich.
nonisolated struct RemoteFinanceGroup: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var emoji: String
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceGroupTransaction: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var groupID: UUID
    var createdBy: UUID?
    var kind: FinanceGroupTransactionKind
    var title: String
    var amount: Double
    var potAmount: Double
    var date: Date
    var category: String
    var notes: String
    var mentionedUserIDs: [UUID] = []
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceGroupShare: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var transactionID: UUID
    var groupID: UUID
    var userID: UUID
    var amount: Double
    var createdBy: UUID?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

// Dieselben vier Rollen wie bei den Listen -- und derselbe Typ, damit die Verwaltung der
// Mitglieder dieselbe Ansicht benutzen kann.
nonisolated struct RemoteFinanceGroupMember: Codable, Equatable, Sendable {
    var groupID: UUID
    var userID: UUID
    var role: RemoteShoppingRole
    var joinedAt: Date
    var notifiesMentions: Bool = true

    var isOwner: Bool { role == .owner }
}

nonisolated struct RemoteFinanceGroupCategoryRule: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var groupID: UUID
    var groupCategory: String
    var ownCategory: String
    var isAutomatic: Bool
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceGroupCategory: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var groupID: UUID
    var name: String
    var emoji: String
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceGroupAttachment: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var transactionID: UUID
    var groupID: UUID
    var createdBy: UUID?
    var fileName: String
    var typeIdentifier: String
    var storagePath: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct FinanceGroupInvite: Codable, Equatable, Sendable {
    var code: String
    var groupID: UUID
    var role: RemoteShoppingRole
    var expiresAt: Date

    // Ein eigener Host, damit ein Gruppencode nie mit einem Listencode verwechselt wird -- beide
    // sind sechs Ziffern.
    var url: URL? {
        var components = URLComponents()
        components.scheme = "yutrack"
        components.host = "group-invite"
        components.queryItems = [URLQueryItem(name: "code", value: code)]
        return components.url
    }
}

nonisolated enum FinanceGroupRecordKind: Sendable {
    case groups
    case transactions
    case shares
    case categoryRules
    case categories
    case attachments
}

nonisolated protocol FinanceGroupService: Sendable {
    func groups(changedSince: Date?) async throws -> [RemoteFinanceGroup]
    func transactions(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupTransaction]
    func shares(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupShare]
    func members(ofGroups groupIDs: [UUID]) async throws -> [RemoteFinanceGroupMember]

    func categoryRules(changedSince: Date?) async throws -> [RemoteFinanceGroupCategoryRule]
    func categories(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupCategory]
    func attachments(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupAttachment]

    func upsert(groups: [RemoteFinanceGroup]) async throws
    func upsert(transactions: [RemoteFinanceGroupTransaction]) async throws
    func upsert(shares: [RemoteFinanceGroupShare]) async throws
    func upsert(categoryRules: [RemoteFinanceGroupCategoryRule]) async throws
    func upsert(categories: [RemoteFinanceGroupCategory]) async throws
    func upsert(attachments: [RemoteFinanceGroupAttachment]) async throws
    func uploadAttachment(_ data: Data, groupID: UUID, attachmentID: UUID) async throws -> String
    func downloadAttachment(path: String) async throws -> Data
    func deleteAttachment(path: String) async throws
    func markDeleted(_ ids: [UUID], of kind: FinanceGroupRecordKind) async throws
    func stamps(of kind: FinanceGroupRecordKind, since: Date) async throws -> [RemoteRowStamp]

    func createInvite(groupID: UUID, role: RemoteShoppingRole) async throws -> FinanceGroupInvite
    func activeInvite(forGroup groupID: UUID) async throws -> FinanceGroupInvite?
    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws
    func revokeInvite(code: String) async throws
    func acceptInvite(code: String) async throws -> UUID
    func setMember(_ member: RemoteFinanceGroupMember) async throws
    func setNotifications(_ enabled: Bool, forGroup groupID: UUID) async throws
    func removeMember(userID: UUID, fromGroup groupID: UUID) async throws
    func transferOwnership(ofGroup groupID: UUID, to userID: UUID) async throws
    func leaveGroup(_ groupID: UUID) async throws
}

nonisolated struct UnconfiguredFinanceGroupService: FinanceGroupService {
    func groups(changedSince: Date?) async throws -> [RemoteFinanceGroup] { throw BackendError.notConfigured }
    func transactions(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupTransaction] { throw BackendError.notConfigured }
    func shares(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupShare] { throw BackendError.notConfigured }
    func members(ofGroups groupIDs: [UUID]) async throws -> [RemoteFinanceGroupMember] { throw BackendError.notConfigured }
    func categoryRules(changedSince: Date?) async throws -> [RemoteFinanceGroupCategoryRule] { throw BackendError.notConfigured }
    func categories(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupCategory] { throw BackendError.notConfigured }
    func attachments(inGroups groupIDs: [UUID], changedSince: Date?) async throws -> [RemoteFinanceGroupAttachment] { throw BackendError.notConfigured }
    func upsert(categories: [RemoteFinanceGroupCategory]) async throws { throw BackendError.notConfigured }
    func upsert(attachments: [RemoteFinanceGroupAttachment]) async throws { throw BackendError.notConfigured }
    func uploadAttachment(_ data: Data, groupID: UUID, attachmentID: UUID) async throws -> String { throw BackendError.notConfigured }
    func downloadAttachment(path: String) async throws -> Data { throw BackendError.notConfigured }
    func deleteAttachment(path: String) async throws { throw BackendError.notConfigured }
    func upsert(groups: [RemoteFinanceGroup]) async throws { throw BackendError.notConfigured }
    func upsert(transactions: [RemoteFinanceGroupTransaction]) async throws { throw BackendError.notConfigured }
    func upsert(shares: [RemoteFinanceGroupShare]) async throws { throw BackendError.notConfigured }
    func upsert(categoryRules: [RemoteFinanceGroupCategoryRule]) async throws { throw BackendError.notConfigured }
    func markDeleted(_ ids: [UUID], of kind: FinanceGroupRecordKind) async throws { throw BackendError.notConfigured }
    func stamps(of kind: FinanceGroupRecordKind, since: Date) async throws -> [RemoteRowStamp] { throw BackendError.notConfigured }
    func createInvite(groupID: UUID, role: RemoteShoppingRole) async throws -> FinanceGroupInvite { throw BackendError.notConfigured }
    func activeInvite(forGroup groupID: UUID) async throws -> FinanceGroupInvite? { throw BackendError.notConfigured }
    func setInviteRole(_ role: RemoteShoppingRole, code: String) async throws { throw BackendError.notConfigured }
    func revokeInvite(code: String) async throws { throw BackendError.notConfigured }
    func acceptInvite(code: String) async throws -> UUID { throw BackendError.notConfigured }
    func setMember(_ member: RemoteFinanceGroupMember) async throws { throw BackendError.notConfigured }
    func setNotifications(_ enabled: Bool, forGroup groupID: UUID) async throws { throw BackendError.notConfigured }
    func removeMember(userID: UUID, fromGroup groupID: UUID) async throws { throw BackendError.notConfigured }
    func transferOwnership(ofGroup groupID: UUID, to userID: UUID) async throws { throw BackendError.notConfigured }
    func leaveGroup(_ groupID: UUID) async throws { throw BackendError.notConfigured }
}
