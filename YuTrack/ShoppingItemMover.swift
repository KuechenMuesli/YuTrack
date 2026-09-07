import Foundation
import SwiftData

// Ein Artikel traegt seine Kategorie als **Namen**, und der gilt nur innerhalb des Layouts seiner
// Liste. Beim Verschieben in eine andere Liste muss er deshalb neu eingeordnet werden -- sonst
// landet er dort in einer Kategorie, die es nicht gibt, und faellt auf "Sonstiges".
//
// Dieselbe Kaskade wie beim Umstellen eines Layouts (`ShoppingLayoutRefiler`): gelernte Regel des
// Ziel-Layouts, sonst die Aehnlichkeitssuche, sonst der Rueckfall.
nonisolated enum ShoppingItemMover {
    @MainActor
    @discardableResult
    static func move(itemIDs: [UUID], to target: ShoppingList, in context: ModelContext) -> [ShoppingListItem] {
        guard !itemIDs.isEmpty, !target.isReadOnlyShare else { return [] }

        let items = ((try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? [])
            .filter { itemIDs.contains($0.id) && $0.list?.id != target.id }
        guard !items.isEmpty else { return [] }

        let categoryNames = targetCategoryNames(for: target, in: context)
        let rules = ((try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []).filter { $0.layout?.id == target.layout?.id }

        // Waechst mit: ein spaeterer Artikel kann sich an den schon eingeordneten orientieren --
        // dasselbe Signal, das ein frisch hinzugefuegter Artikel aus der Liste bekommt.
        var placed = ((try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? [])
            .filter { $0.list?.id == target.id }

        for item in items {
            item.list = target
            item.categoryName = categoryName(for: item, in: categoryNames, rules: rules, placed: placed)
            placed.append(item)
        }

        try? context.save()
        return items
    }

    private static func categoryName(
        for item: ShoppingListItem,
        in categoryNames: [String],
        rules: [ShoppingCategoryRule],
        placed: [ShoppingListItem]
    ) -> String {
        let normalizedName = ShoppingCategoryDefaults.normalized(item.name)
        if let learned = rules.first(where: {
            $0.normalizedItemName == normalizedName && categoryNames.contains($0.categoryName)
        })?.categoryName {
            return learned
        }

        // Bewusst der synchrone Weg: das Verschieben passiert mitten in einer Geste, und ein
        // Modellaufruf je Artikel liesse den Finger warten.
        return ShoppingCategoryResolver.resolveSynchronously(
            itemName: item.name,
            categoryNames: categoryNames,
            existingItems: placed,
            categoryRules: rules
        ).categoryName
    }

    // Die Zielliste kann ein Layout ohne Kategorien haben -- etwa eine frisch angelegte Liste.
    @MainActor
    private static func targetCategoryNames(for target: ShoppingList, in context: ModelContext) -> [String] {
        guard let layout = target.layout else { return [ShoppingCategoryDefaults.fallbackName] }

        var categories = ((try? context.fetch(
            FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []).filter { $0.layout?.id == layout.id }

        if categories.isEmpty {
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
                context.insert(category)
                categories.append(category)
            }
        }

        var names = categories.map(\.name)
        if !names.contains(ShoppingCategoryDefaults.fallbackName) {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
            context.insert(
                ShoppingCategory(
                    name: ShoppingCategoryDefaults.fallbackName,
                    sortOrder: nextSortOrder,
                    layout: layout
                )
            )
            names.append(ShoppingCategoryDefaults.fallbackName)
        }

        return names
    }

    // Dieselbe Kennung, die die Einkaufsliste beim Ziehen mitgibt.
    static let dragScheme = "shoppingitem://"

    nonisolated static func itemID(from url: URL?) -> UUID? {
        guard let text = url?.absoluteString, text.hasPrefix(dragScheme) else { return nil }
        return UUID(uuidString: String(text.dropFirst(dragScheme.count)))
    }
}
