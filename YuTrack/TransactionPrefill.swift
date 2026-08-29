import Foundation

nonisolated struct TransactionPrefill: Identifiable, Sendable, Equatable {
    let id: UUID
    let title: String
    let categoryName: String?

    init(id: UUID = UUID(), title: String, categoryName: String? = nil) {
        self.id = id
        self.title = title
        self.categoryName = categoryName
    }
}
