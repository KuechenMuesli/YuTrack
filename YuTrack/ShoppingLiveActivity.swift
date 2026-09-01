import Foundation
import SwiftData

#if canImport(ActivityKit)
import ActivityKit

@available(iOS 16.1, *)
struct ShoppingLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var nextItems: [ShoppingLiveActivityItem]
        var completedCount: Int
        var activeCount: Int
        var themeID: String?
    }

    var title: String
}

struct ShoppingLiveActivityItem: Codable, Hashable, Identifiable {
    var id: UUID
    var itemIDs: [UUID]
    var name: String
    var quantityText: String
    var isQuantityOne: Bool
}

@available(iOS 16.1, *)
enum ShoppingLiveActivityController {
    static func startOrUpdate(items: [ShoppingListItem], categoryOrder: [String]) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let state = makeState(items: items, categoryOrder: categoryOrder)

        if let existingActivity = Activity<ShoppingLiveActivityAttributes>.activities.first {
            await existingActivity.update(ActivityContent(state: state, staleDate: nil))
            return
        }

        do {
            _ = try Activity.request(
                attributes: ShoppingLiveActivityAttributes(title: String(localized: "Einkauf")),
                content: ActivityContent(state: state, staleDate: nil)
            )
        } catch {
            // Live Activities can be unavailable due to system settings or device limits.
        }
    }

    static func update(items: [ShoppingListItem], categoryOrder: [String]) async {
        guard let activity = Activity<ShoppingLiveActivityAttributes>.activities.first else { return }
        await activity.update(ActivityContent(state: makeState(items: items, categoryOrder: categoryOrder), staleDate: nil))
    }

    static func end() async {
        for activity in Activity<ShoppingLiveActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func makeState(items: [ShoppingListItem], categoryOrder: [String]) -> ShoppingLiveActivityAttributes.ContentState {
        ShoppingLiveActivityAttributes.ContentState(
            nextItems: nextItems(from: items, categoryOrder: categoryOrder),
            completedCount: items.filter(\.isCompleted).count,
            activeCount: activeItemCount(from: items),
            themeID: currentThemeID()
        )
    }

    private static func currentThemeID() -> String {
        var descriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        descriptor.fetchLimit = 1
        let context = ModelContext(YuTrackModelContainer.shared)
        let theme = (try? context.fetch(descriptor))?.first?.theme ?? .standard
        return theme.rawValue
    }

    private static func activeItemCount(from items: [ShoppingListItem]) -> Int {
        var groupedKeys = Set<String>()
        for item in items where !item.isCompleted {
            let key = "\(item.name.normalizedForLiveActivity)|\(item.unit.normalizedForLiveActivity)"
            groupedKeys.insert(key)
        }
        return groupedKeys.count
    }

    private static func nextItems(from items: [ShoppingListItem], categoryOrder: [String]) -> [ShoppingLiveActivityItem] {
        var groupedItems: [String: GroupedShoppingLiveActivityItem] = [:]
        var orderedKeys: [String] = []

        let activeItems = items.filter { !$0.isCompleted }
        
        let sortedItems = activeItems.sorted { a, b in
            let aIndex = categoryOrder.firstIndex(of: a.categoryName) ?? Int.max
            let bIndex = categoryOrder.firstIndex(of: b.categoryName) ?? Int.max
            
            if aIndex != bIndex {
                return aIndex < bIndex
            }
            return a.createdAt > b.createdAt
        }

        for item in sortedItems {
            let key = "\(item.name.normalizedForLiveActivity)|\(item.unit.normalizedForLiveActivity)"
            if var existing = groupedItems[key] {
                existing.itemIDs.append(item.id)
                existing.quantity += item.quantity
                groupedItems[key] = existing
            } else {
                groupedItems[key] = GroupedShoppingLiveActivityItem(
                    id: item.id,
                    itemIDs: [item.id],
                    name: item.name,
                    quantity: item.quantity,
                    unit: item.unit
                )
                orderedKeys.append(key)
            }
        }

        return orderedKeys
            .compactMap { groupedItems[$0] }
            .prefix(5)
            .map { grouped in
                ShoppingLiveActivityItem(
                    id: grouped.id,
                    itemIDs: grouped.itemIDs,
                    name: grouped.name,
                    quantityText: ShoppingUnit.quantityLabel(quantity: grouped.quantity, unit: grouped.unit),
                    isQuantityOne: grouped.quantity == 1
                )
            }
    }
}

private struct GroupedShoppingLiveActivityItem {
    var id: UUID
    var itemIDs: [UUID]
    var name: String
    var quantity: Double
    var unit: String
}

private extension String {
    var normalizedForLiveActivity: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
#endif