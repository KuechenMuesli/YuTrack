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

    @Parameter(title: "Artikel", requestValueDialog: "Was möchtest du auf die Einkaufsliste setzen?")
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
        
        let categoryResolution = await ShoppingCategoryResolver.resolve(
            itemName: trimmedName,
            categoryNames: categories.map(\.name),
            existingItems: existingItems,
            categoryRules: categoryRules
        )

        let newItem = ShoppingListItem(
            name: trimmedName,
            quantity: max(quantity, 0.1),
            unit: ShoppingUnit.defaultUnit,
            categoryName: categoryResolution.categoryName,
            list: selectedList
        )

        context.insert(newItem)
        if categoryResolution.shouldRemember {
            let normalizedName = ShoppingCategoryDefaults.normalized(trimmedName)
            if let existingRule = categoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
                existingRule.categoryName = categoryResolution.categoryName
                existingRule.displayName = trimmedName
                existingRule.updatedAt = Date()
            } else if let layout = selectedLayout {
                context.insert(
                    ShoppingCategoryRule(
                        normalizedItemName: normalizedName,
                        displayName: trimmedName,
                        categoryName: categoryResolution.categoryName,
                        layout: layout
                    )
                )
            }
        }
        try? context.save()

        // Update Live Activity if it is currently running
        var updatedItems = (try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []
        updatedItems = updatedItems.filter { $0.list?.id == listID }

        if !updatedItems.isEmpty {
            let categoryOrder = categories.map(\.name)
            await ShoppingLiveActivityController.update(items: updatedItems, categoryOrder: categoryOrder)
        }

        YuTrackWidgetSnapshotWriter.refresh(in: context)

        return .result(dialog: IntentDialog("\(trimmedName) ist auf \(selectedList.name)."))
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
                "Füge einen Artikel zur Einkaufsliste in \(.applicationName) hinzu",
                "Einkaufsliste in \(.applicationName)",
                "Neuer Artikel in \(.applicationName)",
                "Setze etwas auf \(\.$list) in \(.applicationName)",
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
