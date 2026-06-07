import AppIntents
import Foundation
import SwiftData

@available(iOS 17.0, *)
struct CompleteShoppingLiveActivityItemIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Artikel abhaken"
    static var description = IntentDescription("Hakt einen Artikel auf der Einkaufsliste ab.")

    @Parameter(title: "Artikel-IDs")
    var itemIDsText: String

    init() {}

    init(itemIDs: [UUID]) {
        self.itemIDsText = itemIDs.map(\.uuidString).joined(separator: ",")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let itemIDs = itemIDsText
            .split(separator: ",")
            .compactMap { UUID(uuidString: String($0)) }
        guard !itemIDs.isEmpty else { return .result() }

        let context = ModelContext(YuTrackModelContainer.shared)
        let allItems = try context.fetch(FetchDescriptor<ShoppingListItem>())
        var didChange = false

        for item in allItems where itemIDs.contains(item.id) && !item.isCompleted {
            item.isCompleted = true
            didChange = true
        }

        if didChange {
            try context.save()
            let updatedItems = try context.fetch(
                FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            )
            
            let categories = try context.fetch(
                FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
            )
            let categoryOrder = categories.map(\.name)
            
            await ShoppingLiveActivityController.update(items: updatedItems, categoryOrder: categoryOrder)
        }

        return .result()
    }
}
