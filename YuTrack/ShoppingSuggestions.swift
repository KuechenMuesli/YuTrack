import Foundation

nonisolated struct ShoppingSuggestion {
    let name: String
    let quantity: Double
    let unit: String
}

nonisolated enum ShoppingSuggestionBuilder {
    static func build(
        items: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule]
    ) -> [ShoppingSuggestion] {
        var seen = Set<String>()
        var ranked: [(suggestion: ShoppingSuggestion, usage: Int, order: Int)] = []

        func add(_ suggestion: ShoppingSuggestion, usage: Int) {
            guard seen.insert(ShoppingCategoryDefaults.normalized(suggestion.name)).inserted else { return }
            ranked.append((suggestion, usage, ranked.count))
        }

        for rule in categoryRules {
            let name = rule.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            add(
                ShoppingSuggestion(
                    name: name,
                    quantity: rule.preferredQuantity > 0 ? rule.preferredQuantity : 1,
                    unit: rule.preferredUnit.isEmpty ? ShoppingUnit.defaultUnit : rule.preferredUnit
                ),
                usage: rule.usageCount
            )
        }

        for item in items {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            add(
                ShoppingSuggestion(name: name, quantity: item.quantity, unit: item.unit),
                usage: 0
            )
        }

        return ranked
            .sorted { lhs, rhs in
                lhs.usage == rhs.usage ? lhs.order < rhs.order : lhs.usage > rhs.usage
            }
            .map(\.suggestion)
    }

    static func dueSuggestions(
        _ dues: [ShoppingDueSuggestion],
        categoryRules: [ShoppingCategoryRule]
    ) -> [ShoppingSuggestion] {
        let ruleByName = Dictionary(
            categoryRules.map { ($0.normalizedItemName, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        return dues.map { due in
            let rule = ruleByName[due.normalizedName]
            let displayName = rule.map { $0.displayName.isEmpty ? due.displayName : $0.displayName } ?? due.displayName
            let quantity = rule.map { $0.preferredQuantity > 0 ? $0.preferredQuantity : 1 } ?? 1
            let unit = rule.map { $0.preferredUnit.isEmpty ? ShoppingUnit.defaultUnit : $0.preferredUnit } ?? ShoppingUnit.defaultUnit

            return ShoppingSuggestion(name: displayName, quantity: quantity, unit: unit)
        }
    }
}
