import Foundation
import SwiftData

@Model
class ShoppingLayout {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    
    @Relationship(deleteRule: .cascade, inverse: \ShoppingCategory.layout)
    var categories: [ShoppingCategory] = []
    
    @Relationship(deleteRule: .cascade, inverse: \ShoppingCategoryRule.layout)
    var rules: [ShoppingCategoryRule] = []
    
    @Relationship(inverse: \ShoppingList.layout)
    var lists: [ShoppingList] = []
    
    init(name: String, createdAt: Date = Date()) {
        self.name = name
        self.createdAt = createdAt
    }
}

@Model
class ShoppingList {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    
    var layout: ShoppingLayout?
    
    @Relationship(deleteRule: .cascade, inverse: \ShoppingListItem.list)
    var items: [ShoppingListItem] = []
    
    init(name: String, layout: ShoppingLayout? = nil, createdAt: Date = Date()) {
        self.name = name
        self.layout = layout
        self.createdAt = createdAt
    }
}

@Model
class ShoppingCategory {
    var id: UUID = UUID()
    var name: String
    var sortOrder: Int
    var createdAt: Date
    
    var layout: ShoppingLayout?

    init(name: String, sortOrder: Int, layout: ShoppingLayout? = nil, createdAt: Date = Date()) {
        self.name = name
        self.sortOrder = sortOrder
        self.layout = layout
        self.createdAt = createdAt
    }
}

@Model
class ShoppingListItem {
    var id: UUID = UUID()
    var name: String
    var quantity: Double
    var unit: String
    var categoryName: String
    var isCompleted: Bool
    var createdAt: Date
    
    var list: ShoppingList?

    init(
        name: String,
        quantity: Double = 1,
        unit: String = "Stueck",
        categoryName: String = "Sonstiges",
        isCompleted: Bool = false,
        list: ShoppingList? = nil,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.categoryName = categoryName
        self.isCompleted = isCompleted
        self.list = list
        self.createdAt = createdAt
    }
}

@Model
class ShoppingCategoryRule {
    var id: UUID = UUID()
    var normalizedItemName: String
    var categoryName: String
    var updatedAt: Date

    var layout: ShoppingLayout?

    init(normalizedItemName: String, categoryName: String, layout: ShoppingLayout? = nil, updatedAt: Date = Date()) {
        self.normalizedItemName = normalizedItemName
        self.categoryName = categoryName
        self.layout = layout
        self.updatedAt = updatedAt
    }
}

/// Single source of truth for "which list/layout should this action target when
/// no explicit selection is available" (Siri Shortcuts, Live Activity, quick-add
/// from the food log, first app launch, ...).
///
/// Creates a default layout + list on first use, and self-heals a list that
/// somehow ended up without a layout (e.g. from an interrupted migration).
enum ShoppingDefaultsResolver {
    @discardableResult
    static func resolveDefaultList(in context: ModelContext) -> ShoppingList {
        var layouts = (try? context.fetch(
            FetchDescriptor<ShoppingLayout>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? []

        if layouts.isEmpty {
            let defaultLayout = ShoppingLayout(name: "Standard-Layout")
            context.insert(defaultLayout)
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                context.insert(ShoppingCategory(name: name, sortOrder: index, layout: defaultLayout))
            }
            layouts.append(defaultLayout)
        }

        var lists = (try? context.fetch(
            FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? []

        if lists.isEmpty {
            let defaultList = ShoppingList(name: "Meine Liste", layout: layouts.first)
            context.insert(defaultList)
            lists.append(defaultList)
        }

        let list = lists[0]
        if list.layout == nil {
            list.layout = layouts.first
        }
        return list
    }
}
