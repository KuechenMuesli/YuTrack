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
            let firstUpdatedItem = allItems.first { itemIDs.contains($0.id) }
            let listID = firstUpdatedItem?.list?.id
            let layoutID = firstUpdatedItem?.list?.layout?.id
            
            var updatedItems = try context.fetch(
                FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            )
            updatedItems = updatedItems.filter { $0.list?.id == listID && $0.deletedAt == nil }
            
            var categories = try context.fetch(
                FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
            )
            categories = categories.filter { $0.layout?.id == layoutID }
            let categoryOrder = categories.map(\.name)
            
            await ShoppingLiveActivityController.update(items: updatedItems, categoryOrder: categoryOrder)
            YuTrackWidgetSnapshotWriter.refresh(in: context)
        }

        return .result()
    }
}
