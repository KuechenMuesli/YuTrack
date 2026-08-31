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
    var defaultFinanceCategoryName: String?
    
    @Relationship(deleteRule: .cascade, inverse: \ShoppingListItem.list)
    var items: [ShoppingListItem] = []
    
    init(
        name: String,
        layout: ShoppingLayout? = nil,
        createdAt: Date = Date(),
        defaultFinanceCategoryName: String? = nil
    ) {
        self.name = name
        self.layout = layout
        self.createdAt = createdAt
        self.defaultFinanceCategoryName = defaultFinanceCategoryName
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

nonisolated enum ShoppingCategoryDefaults {
    static let fallbackName = "Sonstiges"
    static let names = ["Obst & Gemüse", "Kühlregal", "Trockenware", "Getränke", fallbackName]

    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

nonisolated enum ShoppingUnit {
    static let defaultUnit = "Stück"
    static let quickUnits = ["Stück", "Packung", "g", "kg", "ml", "l"]

    private static let canonicalByVariant: [String: String] = [
        "stueck": defaultUnit,
        "stuck": defaultUnit,
        "stk": defaultUnit,
        "stck": defaultUnit,
        "x": defaultUnit,
        "packung": "Packung",
        "packungen": "Packung",
        "pack": "Packung",
        "pck": "Packung",
        "pkg": "Packung",
        "paket": "Packung",
        "g": "g",
        "gr": "g",
        "gramm": "g",
        "kg": "kg",
        "kilo": "kg",
        "kilogramm": "kg",
        "ml": "ml",
        "milliliter": "ml",
        "l": "l",
        "ltr": "l",
        "liter": "l",
        "glas": "Glas",
        "glaeser": "Glas",
        "dose": "Dose",
        "dosen": "Dose",
        "flasche": "Flasche",
        "flaschen": "Flasche",
        "becher": "Becher",
        "beutel": "Beutel",
        "bund": "Bund",
        "tuete": "Tüte",
        "tueten": "Tüte",
        "schale": "Schale",
        "schalen": "Schale",
        "scheibe": "Scheibe",
        "scheiben": "Scheibe",
        "riegel": "Riegel",
        "tafel": "Tafel",
        "tafeln": "Tafel",
        "karton": "Karton",
        "kartons": "Karton",
        "kiste": "Kiste",
        "kisten": "Kiste",
        "kasten": "Kasten",
        "kaesten": "Kasten",
        "kopf": "Kopf",
        "koepfe": "Kopf",
        "netz": "Netz",
        "netze": "Netz",
        "topf": "Topf",
        "toepfe": "Topf",
        "rolle": "Rolle",
        "rollen": "Rolle",
        "stange": "Stange",
        "stangen": "Stange"
    ]

    static func recognizedUnit(
        _ rawUnit: String,
        language: ShoppingVoiceLanguage = .current
    ) -> String? {
        let trimmed = rawUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = variantKey(trimmed)
        return canonicalByVariant[key] ?? language.unitVariants[key]
    }

    static func canonical(
        _ rawUnit: String,
        language: ShoppingVoiceLanguage = .current
    ) -> String {
        let trimmed = rawUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultUnit }
        return recognizedUnit(trimmed, language: language) ?? trimmed
    }

    static func displayName(
        _ rawUnit: String,
        quantity: Double = 1,
        language: ShoppingVoiceLanguage = .current
    ) -> String {
        let canonicalUnit = canonical(rawUnit, language: language)
        guard let name = language.unitNames[canonicalUnit] else { return canonicalUnit }
        return name.form(for: quantity)
    }

    static func quantityLabel(
        quantity: Double,
        unit: String,
        language: ShoppingVoiceLanguage = .current
    ) -> String {
        "\(formattedQuantity(quantity)) \(displayName(unit, quantity: quantity, language: language))"
    }

    static func formattedQuantity(_ quantity: Double) -> String {
        if quantity.rounded() == quantity {
            return String(format: "%.0f", quantity)
        }
        return String(format: "%.1f", quantity)
    }

    private static func variantKey(_ unit: String) -> String {
        unit.localizedLowercase
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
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
    @Attribute(.externalStorage) var imageData: Data?
    var imageThumbnailData: Data?
    
    var list: ShoppingList?

    init(
        name: String,
        quantity: Double = 1,
        unit: String = ShoppingUnit.defaultUnit,
        categoryName: String = ShoppingCategoryDefaults.fallbackName,
        isCompleted: Bool = false,
        list: ShoppingList? = nil,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.quantity = quantity
        self.unit = ShoppingUnit.canonical(unit)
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
    var displayName: String = ""
    var categoryName: String
    var preferredUnit: String = ""
    var preferredQuantity: Double = 0
    var usageCount: Int = 0
    var updatedAt: Date

    var layout: ShoppingLayout?

    init(
        normalizedItemName: String,
        displayName: String = "",
        categoryName: String,
        preferredUnit: String = "",
        preferredQuantity: Double = 0,
        usageCount: Int = 0,
        layout: ShoppingLayout? = nil,
        updatedAt: Date = Date()
    ) {
        self.normalizedItemName = normalizedItemName
        self.displayName = displayName
        self.categoryName = categoryName
        self.preferredUnit = preferredUnit
        self.preferredQuantity = preferredQuantity
        self.usageCount = usageCount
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
    static let lastUsedListIDKey = "lastUsedShoppingListID"

    static var lastUsedListID: UUID? {
        get {
            guard let stored = UserDefaults.standard.string(forKey: lastUsedListIDKey) else { return nil }
            return UUID(uuidString: stored)
        }
        set {
            UserDefaults.standard.set(newValue?.uuidString ?? "", forKey: lastUsedListIDKey)
        }
    }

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

        let list = lastUsedListID.flatMap { id in lists.first { $0.id == id } } ?? lists[0]
        if list.layout == nil {
            list.layout = layouts.first
        }
        return list
    }

    static func resolveList(withID id: UUID?, in context: ModelContext) -> ShoppingList {
        guard let id else { return resolveDefaultList(in: context) }

        let descriptor = FetchDescriptor<ShoppingList>(predicate: #Predicate { $0.id == id })
        guard let list = try? context.fetch(descriptor).first else {
            return resolveDefaultList(in: context)
        }

        if list.layout == nil {
            list.layout = (try? context.fetch(
                FetchDescriptor<ShoppingLayout>(sortBy: [SortDescriptor(\.createdAt)])
            ))?.first
        }
        return list
    }
}
