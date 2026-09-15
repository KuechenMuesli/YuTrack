import Foundation
import SwiftData

@Model
class ShoppingLayout {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()

    // Gesetzt, wenn dieses Layout ueber eine geteilte Liste hereinkam. Es gehoert dann nur
    // zu dieser einen Liste und laesst sich nicht bearbeiten -- der Eigentuemer der Liste
    // bestimmt seinen Inhalt. In der Layout-Uebersicht steht es deshalb nicht bei den eigenen,
    // sondern in einem eigenen Abschnitt, aus dem sich eine eigene Kopie anlegen laesst.
    var sharedFromListID: UUID?

    var isGuestLayout: Bool {
        sharedFromListID != nil
    }
    
    // CloudKit verlangt to-many-Beziehungen optional; nach aussen bleiben es Arrays.
    @Relationship(deleteRule: .cascade, inverse: \ShoppingCategory.layout)
    var categoriesValue: [ShoppingCategory]?

    @Relationship(deleteRule: .cascade, inverse: \ShoppingCategoryRule.layout)
    var rulesValue: [ShoppingCategoryRule]?

    @Relationship(inverse: \ShoppingList.layout)
    var listsValue: [ShoppingList]?

    var categories: [ShoppingCategory] {
        get { categoriesValue ?? [] }
        set { categoriesValue = newValue }
    }

    var rules: [ShoppingCategoryRule] {
        get { rulesValue ?? [] }
        set { rulesValue = newValue }
    }

    var lists: [ShoppingList] {
        get { listsValue ?? [] }
        set { listsValue = newValue }
    }
    
    init(name: String, createdAt: Date = Date()) {
        self.name = name
        self.createdAt = createdAt
    }
}

extension ShoppingLayout {
    static func makeWithDefaultCategories(name: String, in context: ModelContext) -> ShoppingLayout {
        let layout = ShoppingLayout(name: name)
        context.insert(layout)
        seedDefaultCategories(into: layout, context: context)
        return layout
    }

    @discardableResult
    static func seedDefaultCategories(into layout: ShoppingLayout, context: ModelContext) -> [ShoppingCategory] {
        ShoppingCategoryDefaults.names.enumerated().map { index, name in
            let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
            context.insert(category)
            return category
        }
    }
}

@Model
class ShoppingList {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()
    // Reihenfolge in der Uebersicht, vom Nutzer gezogen. Alle Bestandslisten stehen auf 0 und
    // behalten damit ihre bisherige Ordnung nach `createdAt`, bis einmal umsortiert wird.
    var sortOrder: Int = 0
    
    var emoji: String = ""

    static let fallbackEmoji = "\u{1F6D2}"

    var displayEmoji: String {
        emoji.isEmpty ? ShoppingList.fallbackEmoji : emoji
    }

    var layout: ShoppingLayout?
    var defaultFinanceCategoryName: String?
    var hasCustomLayoutChoice: Bool = false
    var financeGroupID: UUID?

    // Ob eine Liste geteilt ist, steht nicht mehr am Modell, sondern in der Mitgliederliste auf
    // dem Server. Die Felder darunter stammen aus der abgeloesten iCloud-Freigabe; sie bleiben
    // stehen, damit der gerade erst umgezogene Speicher nicht noch einmal wandern muss.
    @MainActor
    var isShared: Bool {
        ShoppingMemberDirectory.shared.isShared(listID: id)
    }

    @MainActor
    var isSharedByMe: Bool {
        ShoppingMemberDirectory.shared.isOwner(of: id)
    }

    @MainActor
    var isReadOnlyShare: Bool {
        ShoppingMemberDirectory.shared.isReadOnly(listID: id)
    }

    @MainActor
    var seatStatus: RemoteSeatStatus? {
        ShoppingMemberDirectory.shared.seats(of: id)
    }

    @MainActor
    var isLockedBySeats: Bool {
        ShoppingMemberDirectory.shared.isLockedBySeats(listID: id)
    }

    @MainActor
    var isLockedByOwnPlan: Bool {
        ShoppingMemberDirectory.shared.isLockedByOwnPlan(listID: id)
    }

    @MainActor
    var shareOwnerName: String? {
        ShoppingMemberDirectory.shared.ownerDisplayName(of: id)
    }

    @MainActor
    var shareMemberCount: Int {
        ShoppingMemberDirectory.shared.otherParticipantCount(of: id)
    }

    var shareZoneName: String?
    var shareZoneOwnerName: String?
    var shareOwnerDisplayName: String?
    var sharePermissionRaw: String?
    var shareParticipantCount: Int = 0
    var isShareOwner: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \ShoppingListItem.list)
    var itemsValue: [ShoppingListItem]?

    var items: [ShoppingListItem] {
        get { itemsValue ?? [] }
        set { itemsValue = newValue }
    }

    // Was auf dem Zettel steht. `items` traegt auch die zuletzt geloeschten -- wer den Zettel
    // zeichnet, zaehlt oder verschickt, nimmt diese hier.
    var activeItems: [ShoppingListItem] {
        items.filter { $0.deletedAt == nil }
    }

    var recentlyDeletedItems: [ShoppingListItem] {
        items.filter { $0.deletedAt != nil }
    }
    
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
    var name: String = ""
    var sortOrder: Int = 0
    var createdAt: Date = Date()
    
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
    static let metricQuickUnits = ["Stück", "Packung", "g", "kg", "ml", "l"]
    static let imperialQuickUnits = ["Stück", "Packung", "oz", "lb", "fl oz", "gal"]

    static func quickUnits(for system: MeasurementSystem = .current) -> [String] {
        switch system {
        case .metric: return metricQuickUnits
        case .imperial: return imperialQuickUnits
        }
    }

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
        "oz": "oz",
        "lb": "lb",
        "lbs": "lb",
        "floz": "fl oz",
        "qt": "qt",
        "gal": "gal",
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

    static func compoundUnit(
        _ first: String,
        _ second: String,
        language: ShoppingVoiceLanguage = .current
    ) -> String? {
        guard recognizedUnit(first, language: language) == nil else { return nil }
        return recognizedUnit("\(first) \(second)", language: language)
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
        language: ShoppingVoiceLanguage = .current,
        system: MeasurementSystem = .current
    ) -> String {
        let value = converted(quantity: quantity, unit: unit, to: system, language: language)
        return "\(formattedQuantity(value.quantity)) \(displayName(value.unit, quantity: value.quantity, language: language))"
    }

    static func measurementSystem(of canonicalUnit: String) -> MeasurementSystem? {
        guard gramsPerMassUnit[canonicalUnit] != nil || millilitersPerVolumeUnit[canonicalUnit] != nil else {
            return nil
        }
        return imperialUnits.contains(canonicalUnit) ? .imperial : .metric
    }

    static func converted(
        quantity: Double,
        unit: String,
        to targetSystem: MeasurementSystem,
        language: ShoppingVoiceLanguage = .current
    ) -> (quantity: Double, unit: String) {
        let canonicalUnit = canonical(unit, language: language)
        guard let unitSystem = measurementSystem(of: canonicalUnit), unitSystem != targetSystem else {
            return (quantity, canonicalUnit)
        }
        if let gramsPerUnit = gramsPerMassUnit[canonicalUnit] {
            return scaledMass(grams: quantity * gramsPerUnit, to: targetSystem)
        }
        if let millilitersPerUnit = millilitersPerVolumeUnit[canonicalUnit] {
            return scaledVolume(milliliters: quantity * millilitersPerUnit, to: targetSystem)
        }
        return (quantity, canonicalUnit)
    }

    private static func scaledMass(
        grams: Double,
        to targetSystem: MeasurementSystem
    ) -> (quantity: Double, unit: String) {
        switch targetSystem {
        case .metric:
            return grams < 1000 ? (grams, "g") : (grams / 1000, "kg")
        case .imperial:
            let ounces = grams / gramsPerOunce
            return ounces < ouncesPerPound ? (ounces, "oz") : (ounces / ouncesPerPound, "lb")
        }
    }

    private static func scaledVolume(
        milliliters: Double,
        to targetSystem: MeasurementSystem
    ) -> (quantity: Double, unit: String) {
        switch targetSystem {
        case .metric:
            return milliliters < 1000 ? (milliliters, "ml") : (milliliters / 1000, "l")
        case .imperial:
            let fluidOunces = milliliters / millilitersPerFluidOunce
            if fluidOunces < fluidOuncesPerQuart { return (fluidOunces, "fl oz") }
            if fluidOunces < fluidOuncesPerGallon { return (fluidOunces / fluidOuncesPerQuart, "qt") }
            return (fluidOunces / fluidOuncesPerGallon, "gal")
        }
    }

    static func formattedQuantity(_ quantity: Double) -> String {
        if quantity.rounded() == quantity {
            return String(format: "%.0f", quantity)
        }
        return String(format: "%.1f", quantity)
    }

    private static let gramsPerOunce = 28.349523125
    private static let ouncesPerPound = 16.0
    private static let millilitersPerFluidOunce = 29.5735295625
    private static let fluidOuncesPerQuart = 32.0
    private static let fluidOuncesPerGallon = 128.0

    private static let gramsPerMassUnit: [String: Double] = [
        "g": 1,
        "kg": 1000,
        "oz": gramsPerOunce,
        "lb": gramsPerOunce * ouncesPerPound
    ]

    private static let millilitersPerVolumeUnit: [String: Double] = [
        "ml": 1,
        "l": 1000,
        "fl oz": millilitersPerFluidOunce,
        "qt": millilitersPerFluidOunce * fluidOuncesPerQuart,
        "gal": millilitersPerFluidOunce * fluidOuncesPerGallon
    ]

    private static let imperialUnits: Set<String> = ["oz", "lb", "fl oz", "qt", "gal"]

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
    var name: String = ""
    var quantity: Double = 0
    var unit: String = ""
    var categoryName: String = ""
    var isCompleted: Bool = false
    var createdAt: Date = Date()
    // Gesetzt statt geloescht: der Artikel steht dann unter "Zuletzt gelöscht" und laesst sich
    // 30 Tage lang zurueckholen. Optional, damit CloudKit das Schema ohne Migration erweitert.
    var deletedAt: Date?
    @Attribute(.externalStorage) var imageData: Data?
    var imageThumbnailData: Data?
    // Wo das Bild auf dem Server liegt. Gesetzt nach dem Hochladen und beim Empfangen -- ist es
    // gesetzt und `imageData` leer, steht der Download aus.
    var remoteImagePath: String?
    
    var list: ShoppingList?

    // Wer den Artikel angelegt hat -- die Nutzerkennung aus dem Konto, gesetzt beim Anwenden
    // eines empfangenen Datensatzes. Nur in geteilten Listen ausgewertet.
    var addedByUserRecordName: String?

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
    var normalizedItemName: String = ""
    var displayName: String = ""
    var categoryName: String = ""
    var preferredUnit: String = ""
    var preferredQuantity: Double = 0
    var usageCount: Int = 0
    var updatedAt: Date = Date()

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

// Ein Layout kopieren heisst: eigene Kennung, eigene Kategorien, eigene Regeln. Danach verbindet
// die Kopie nichts mehr mit ihrer Vorlage -- genau das ist der Zweck, sowohl bei einem Community-
// Layout als auch bei einem, das ueber eine geteilte Liste hereinkam.
@MainActor
enum ShoppingLayoutDuplicator {
    @discardableResult
    static func copy(name: String, categoryNames: [String], in context: ModelContext) -> ShoppingLayout {
        let copy = ShoppingLayout(name: name)
        context.insert(copy)

        for (index, categoryName) in categoryNames.enumerated() {
            context.insert(ShoppingCategory(name: categoryName, sortOrder: index, layout: copy))
        }

        try? context.save()
        return copy
    }

    // Die gelernten Regeln fahren mit: sie zeigen auf Kategorienamen, und die sind in der Kopie
    // dieselben. Ohne sie faengt die Kopie beim Einordnen wieder bei null an.
    @discardableResult
    static func copy(_ layout: ShoppingLayout, in context: ModelContext) -> ShoppingLayout {
        let categoryNames = layout.categories
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.name)
        let copy = copy(name: layout.name, categoryNames: categoryNames, in: context)

        for rule in layout.rules {
            context.insert(
                ShoppingCategoryRule(
                    normalizedItemName: rule.normalizedItemName,
                    displayName: rule.displayName,
                    categoryName: rule.categoryName,
                    preferredUnit: rule.preferredUnit,
                    preferredQuantity: rule.preferredQuantity,
                    usageCount: rule.usageCount,
                    layout: copy,
                    updatedAt: rule.updatedAt
                )
            )
        }

        try? context.save()
        return copy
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
            layouts.append(ShoppingLayout.makeWithDefaultCategories(name: "Standard-Layout", in: context))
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
