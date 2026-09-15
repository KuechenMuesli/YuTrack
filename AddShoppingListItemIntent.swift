import AppIntents
import SwiftData
import SwiftUI

@available(iOS 17.0, *)
struct ShoppingListEntity: AppEntity {
    let id: UUID
    let name: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Einkaufsliste")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    static var defaultQuery = ShoppingListEntityQuery()
}

@available(iOS 17.0, *)
struct ShoppingListEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ShoppingListEntity] {
        allEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [ShoppingListEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allEntities() }
        return allEntities().filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ShoppingListEntity] {
        allEntities()
    }

    @MainActor
    private func allEntities() -> [ShoppingListEntity] {
        let context = YuTrackModelContainer.shared.mainContext
        ShoppingDefaultsResolver.resolveDefaultList(in: context)

        let lists = (try? context.fetch(
            FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? []
        return lists.map { ShoppingListEntity(id: $0.id, name: $0.name) }
    }
}

@available(iOS 17.0, *)
struct AddShoppingListItemIntent: AppIntent {
    static var title: LocalizedStringResource = "Auf Einkaufsliste setzen"
    static var description: IntentDescription = "Fügt einen neuen Artikel zur Einkaufsliste hinzu."
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Artikel", requestValueDialog: "Was soll auf die Einkaufsliste? Mehrere Artikel gehen in einem Satz.")
    var itemName: String

    @Parameter(title: "Menge", default: 1.0)
    var quantity: Double

    @Parameter(title: "Liste")
    var list: ShoppingListEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmedName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw IntentError.emptyName
        }

        let context = YuTrackModelContainer.shared.mainContext

        let selectedList = ShoppingDefaultsResolver.resolveList(withID: list?.id, in: context)
        let selectedLayout = selectedList.layout
        let layoutID = selectedLayout?.id
        
        var categories = (try? context.fetch(
            FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []
        categories = categories.filter { $0.layout?.id == layoutID }
        
        if categories.isEmpty, let layout = selectedLayout {
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
                context.insert(category)
                categories.append(category)
            }
        } else if !categories.contains(where: { $0.name == ShoppingCategoryDefaults.fallbackName }), let layout = selectedLayout {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
            let fallbackCategory = ShoppingCategory(
                name: ShoppingCategoryDefaults.fallbackName,
                sortOrder: nextSortOrder,
                layout: layout
            )
            context.insert(fallbackCategory)
            categories.append(fallbackCategory)
        }
        
        let listID = selectedList.id
        var existingItems = (try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []
        existingItems = existingItems.filter { $0.list?.id == listID }
        
        var categoryRules = (try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []
        categoryRules = categoryRules.filter { $0.layout?.id == layoutID }
        
        // Diktiertes geht durch dieselbe Kette wie in der App: "Kaffee, Marmelade und Gurke" sind
        // drei Artikel, nicht einer, und "zwei Kilo Hackfleisch" traegt Menge und Einheit mit.
        let knownItems = ShoppingKnownItemBuilder.build(items: existingItems, categoryRules: categoryRules)
        var parsed = await ShoppingUtteranceInterpreter.interpret(trimmedName, knownItems: knownItems)
        if parsed.isEmpty {
            parsed = [ShoppingItemParser.Result(name: trimmedName, quantity: 1, unit: ShoppingUnit.defaultUnit)]
        }

        // Die Mengen-Angabe des Intents greift nur, wenn genau ein Artikel entstand und dabei keine
        // Menge gesagt wurde -- sonst waere unklar, auf welchen der Artikel sie sich bezieht.
        let usesParameterQuantity = parsed.count == 1 && parsed[0].quantity == 1

        var addedNames: [String] = []
        for result in parsed {
            let categoryResolution = await ShoppingCategoryResolver.resolve(
                itemName: result.name,
                categoryNames: categories.map(\.name),
                existingItems: existingItems,
                categoryRules: categoryRules
            )

            context.insert(
                ShoppingListItem(
                    name: result.name,
                    quantity: max(usesParameterQuantity ? quantity : result.quantity, 0.1),
                    unit: result.unit,
                    categoryName: categoryResolution.categoryName,
                    list: selectedList
                )
            )
            addedNames.append(result.name)
            ShoppingPurchaseHistory.record(name: result.name, listID: listID, in: context)

            guard categoryResolution.shouldRemember else { continue }
            let normalizedName = ShoppingCategoryDefaults.normalized(result.name)
            if let existingRule = categoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
                existingRule.categoryName = categoryResolution.categoryName
                existingRule.displayName = result.name
                existingRule.updatedAt = Date()
            } else if let layout = selectedLayout {
                let rule = ShoppingCategoryRule(
                    normalizedItemName: normalizedName,
                    displayName: result.name,
                    categoryName: categoryResolution.categoryName,
                    layout: layout
                )
                context.insert(rule)
                categoryRules.append(rule)
            }
        }
        try? context.save()

        // Update Live Activity if it is currently running
        var updatedItems = (try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []
        updatedItems = updatedItems.filter { $0.list?.id == listID && $0.deletedAt == nil }

        if !updatedItems.isEmpty {
            let categoryOrder = categories.map(\.name)
            await ShoppingLiveActivityController.update(items: updatedItems, categoryOrder: categoryOrder)
        }

        YuTrackWidgetSnapshotWriter.refresh(in: context)

        return .result(dialog: IntentDialog(Self.confirmation(for: addedNames, list: selectedList.name)))
    }

    static func confirmation(for names: [String], list: String) -> LocalizedStringResource {
        switch names.count {
        case 0: "Es war nichts zu erkennen."
        case 1: "\(names[0]) ist auf \(list)."
        case 2: "\(names[0]) und \(names[1]) sind auf \(list)."
        default: "\(names.count) Artikel sind auf \(list): \(names.joined(separator: ", "))."
        }
    }

    enum IntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
        case emptyName

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .emptyName: return "Der Name des Artikels darf nicht leer sein."
            }
        }
    }
}

@available(iOS 17.0, *)
struct YuTrackAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddShoppingListItemIntent(),
            phrases: [
                "Setze etwas auf meine Einkaufsliste in \(.applicationName)",
                "Setz etwas auf meine Einkaufsliste in \(.applicationName)",
                "Setz was auf die Einkaufsliste in \(.applicationName)",
                "Füge einen Artikel zur Einkaufsliste in \(.applicationName) hinzu",
                "Einkaufsliste in \(.applicationName)",
                "Neuer Artikel in \(.applicationName)",
                "Setze etwas auf \(\.$list) in \(.applicationName)",
                "Setz etwas auf \(\.$list) in \(.applicationName)",
                "Artikel auf \(\.$list) in \(.applicationName)",
                "Füge etwas zu \(\.$list) in \(.applicationName) hinzu"
            ],
            shortTitle: "Auf Einkaufsliste setzen",
            systemImageName: "cart.badge.plus",
            parameterPresentation: ParameterPresentation(
                for: \.$list,
                summary: Summary("Artikel auf \(\.$list) setzen"),
                optionsCollections: {
                    OptionsCollection(
                        ShoppingListEntityQuery(),
                        title: "Einkaufslisten",
                        systemImageName: "list.bullet"
                    )
                }
            )
        )
        
        AppShortcut(
            intent: AddFinanceTransactionIntent(),
            phrases: [
                "Erstelle eine Finanzbuchung in \(.applicationName)",
                "Neue Buchung in \(.applicationName)",
                "Finanzbuchung in \(.applicationName)"
            ],
            shortTitle: "Finanzbuchung",
            systemImageName: "eurosign.circle"
        )
        
        AppShortcut(
            intent: GetFinanceCategoriesIntent(),
            phrases: [
                "Hole Finanzkategorien aus \(.applicationName)",
                "Finanzkategorien in \(.applicationName)",
                "Kategorien aus \(.applicationName)"
            ],
            shortTitle: "Finanzkategorien",
            systemImageName: "tag"
        )
    }
}
