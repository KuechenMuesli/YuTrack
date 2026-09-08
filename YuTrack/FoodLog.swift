import SwiftData
import Foundation

@Model
class FoodLog {
    var id: UUID = UUID()
    var name: String = ""
    var calories: Int = 0
    var date: Date = Date()
    var barcode: String?
    var servingDescription: String?
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    var icon: String?
    // Der zuletzt nach Health geschriebene Stand dieses Eintrags. Ohne ihn wuesste der Export
    // nicht, was sich geaendert hat, und muesste jedes Mal alles neu schreiben.
    var healthSyncFingerprint: String?

    init(
        name: String,
        calories: Int,
        date: Date,
        barcode: String? = nil,
        servingDescription: String? = nil,
        proteinGrams: Double? = nil,
        fatGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        icon: String? = nil
    ) {
        self.name = name
        self.calories = calories
        self.date = date
        self.barcode = barcode
        self.servingDescription = servingDescription
        self.proteinGrams = proteinGrams
        self.fatGrams = fatGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.icon = icon
    }
}

@Model
class FoodIconRule {
    var id: UUID = UUID()
    var key: String = ""
    var icon: String = ""
    var productName: String = ""
    var barcode: String?
    var updatedAt: Date = Date()

    init(
        key: String,
        icon: String,
        productName: String,
        barcode: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.key = key
        self.icon = icon
        self.productName = productName
        self.barcode = barcode
        self.updatedAt = updatedAt
    }

    static func key(barcode: String?, name: String) -> String {
        let trimmedBarcode = barcode?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedBarcode, !trimmedBarcode.isEmpty {
            return "barcode:\(trimmedBarcode)"
        }
        return "name:\(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE")).replacingOccurrences(of: "ß", with: "ss").trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase)"
    }
}

@Model
class FoodLogDayStatus {
    var id: UUID = UUID()
    var date: Date = Date()
    var isComplete: Bool = false

    init(date: Date, isComplete: Bool = true) {
        self.date = Calendar.current.startOfDay(for: date)
        self.isComplete = isComplete
    }
}

@Model
class CustomFoodRecipe {
    var id: UUID = UUID()
    var name: String = ""
    var unitName: String = ""
    var calories: Int = 0
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    var ingredientsJSON: String?
    var createdAt: Date = Date()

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

@Model
class FoodServingRule {
    var id: UUID = UUID()
    var key: String = ""
    var title: String = ""
    var defaultQuantity: Double = 0
    var unit: String = ""
    var gramEquivalent: Double?
    var updatedAt: Date = Date()

    init(
        key: String,
        title: String,
        defaultQuantity: Double = 1.0,
        unit: String,
        gramEquivalent: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.key = key
        self.title = title
        self.defaultQuantity = defaultQuantity
        self.unit = unit
        self.gramEquivalent = gramEquivalent
        self.updatedAt = updatedAt
    }
}

