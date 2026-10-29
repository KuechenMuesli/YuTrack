import Foundation

nonisolated struct TransactionPrefill: Identifiable, Sendable, Equatable {
    let id: UUID
    let title: String
    let categoryName: String?
    let groupID: UUID?
    let savingsPotID: UUID?

    init(
        id: UUID = UUID(),
        title: String,
        categoryName: String? = nil,
        groupID: UUID? = nil,
        savingsPotID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.categoryName = categoryName
        self.groupID = groupID
        self.savingsPotID = savingsPotID
    }
}
