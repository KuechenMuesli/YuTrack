import Foundation
import SwiftData

@Model
class ShoppingCategory {
    var id: UUID = UUID()
    var name: String
    var sortOrder: Int
    var createdAt: Date

    init(name: String, sortOrder: Int, createdAt: Date = Date()) {
        self.name = name
        self.sortOrder = sortOrder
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

    init(
        name: String,
        quantity: Double = 1,
        unit: String = "Stueck",
        categoryName: String = "Sonstiges",
        isCompleted: Bool = false,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.categoryName = categoryName
        self.isCompleted = isCompleted
        self.createdAt = createdAt
    }
}

@Model
class ShoppingCategoryRule {
    var id: UUID = UUID()
    var normalizedItemName: String
    var categoryName: String
    var updatedAt: Date

    init(normalizedItemName: String, categoryName: String, updatedAt: Date = Date()) {
        self.normalizedItemName = normalizedItemName
        self.categoryName = categoryName
        self.updatedAt = updatedAt
    }
}
