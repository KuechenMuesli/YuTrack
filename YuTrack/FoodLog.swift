import SwiftData
import Foundation

@Model
class FoodLog {
    var id: UUID = UUID()
    var name: String
    var calories: Int
    var date: Date
    var barcode: String?
    var servingDescription: String?
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?

    init(
        name: String,
        calories: Int,
        date: Date,
        barcode: String? = nil,
        servingDescription: String? = nil,
        proteinGrams: Double? = nil,
        fatGrams: Double? = nil,
        carbohydrateGrams: Double? = nil
    ) {
        self.name = name
        self.calories = calories
        self.date = date
        self.barcode = barcode
        self.servingDescription = servingDescription
        self.proteinGrams = proteinGrams
        self.fatGrams = fatGrams
        self.carbohydrateGrams = carbohydrateGrams
    }
}

@Model
class FoodLogDayStatus {
    var id: UUID = UUID()
    var date: Date
    var isComplete: Bool

    init(date: Date, isComplete: Bool = true) {
        self.date = Calendar.current.startOfDay(for: date)
        self.isComplete = isComplete
    }
}

@Model
class CustomFoodRecipe {
    var id: UUID = UUID()
    var name: String
    var unitName: String
    var calories: Int
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    var ingredientsJSON: String?
    var createdAt: Date

    init(
        name: String,
        unitName: String,
        calories: Int,
        proteinGrams: Double? = nil,
        fatGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        ingredients: [FoodRecipeIngredient] = [],
        createdAt: Date = Date()
    ) {
        self.name = name
        self.unitName = unitName
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.fatGrams = fatGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.ingredientsJSON = Self.encodedIngredients(ingredients)
        self.createdAt = createdAt
    }

    var ingredients: [FoodRecipeIngredient] {
        get {
            guard let data = ingredientsJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([FoodRecipeIngredient].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            ingredientsJSON = Self.encodedIngredients(newValue)
        }
    }

    private static func encodedIngredients(_ ingredients: [FoodRecipeIngredient]) -> String {
        guard let data = try? JSONEncoder().encode(ingredients),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
