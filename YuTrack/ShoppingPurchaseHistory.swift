import Foundation
import SwiftData

@Model
class ShoppingPurchaseEvent {
    var id: UUID = UUID()
    var normalizedItemName: String = ""
    var displayName: String = ""
    var listID: UUID?
    var occurredAt: Date = Date()

    init(
        normalizedItemName: String,
        displayName: String,
        listID: UUID?,
        occurredAt: Date = Date()
    ) {
        self.normalizedItemName = normalizedItemName
        self.displayName = displayName
        self.listID = listID
        self.occurredAt = occurredAt
    }
}

enum ShoppingPurchaseHistory {
    static let maximumEventsPerItem = 20
    static let retentionDays = 400.0

    static func record(name: String, listID: UUID?, in context: ModelContext) {
        let normalizedName = ShoppingCategoryDefaults.normalized(name)
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty, !displayName.isEmpty else { return }

        context.insert(
            ShoppingPurchaseEvent(
                normalizedItemName: normalizedName,
                displayName: displayName,
                listID: listID
            )
        )
        prune(normalizedItemName: normalizedName, listID: listID, in: context)
    }

    static func records(forListID listID: UUID, in context: ModelContext) -> [ShoppingPurchaseRecord] {
        let events = (try? context.fetch(
            FetchDescriptor<ShoppingPurchaseEvent>(
                predicate: #Predicate { $0.listID == listID },
                sortBy: [SortDescriptor(\.occurredAt)]
            )
        )) ?? []
        return records(from: events, listID: listID)
    }

    static func records(from events: [ShoppingPurchaseEvent], listID: UUID) -> [ShoppingPurchaseRecord] {
        events
            .filter { $0.listID == listID && !$0.normalizedItemName.isEmpty }
            .map {
                ShoppingPurchaseRecord(
                    normalizedName: $0.normalizedItemName,
                    displayName: $0.displayName,
                    occurredAt: $0.occurredAt
                )
            }
    }

    static func deleteEvents(forListID listID: UUID, in context: ModelContext) {
        for event in fetchEvents(in: context) where event.listID == listID {
            context.delete(event)
        }
    }

    private static func prune(normalizedItemName: String, listID: UUID?, in context: ModelContext) {
        let descriptor = FetchDescriptor<ShoppingPurchaseEvent>(
            predicate: #Predicate { $0.normalizedItemName == normalizedItemName },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        )
        let events = ((try? context.fetch(descriptor)) ?? []).filter { $0.listID == listID }
        let expiry = Date().addingTimeInterval(-retentionDays * 86_400)

        for (index, event) in events.enumerated()
        where index >= maximumEventsPerItem || event.occurredAt < expiry {
            context.delete(event)
        }
    }

    private static func fetchEvents(in context: ModelContext) -> [ShoppingPurchaseEvent] {
        (try? context.fetch(FetchDescriptor<ShoppingPurchaseEvent>())) ?? []
    }
}
