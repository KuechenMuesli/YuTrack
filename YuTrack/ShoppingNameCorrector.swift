import Foundation

nonisolated struct ShoppingKnownItem {
    let name: String
    let preferredUnit: String?

    init(name: String, preferredUnit: String? = nil) {
        self.name = name
        self.preferredUnit = preferredUnit
    }
}

nonisolated enum ShoppingNameCorrector {
    static func match(for name: String, in knownItems: [ShoppingKnownItem]) -> ShoppingKnownItem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !knownItems.isEmpty else { return nil }

        let normalizedName = ShoppingCategoryDefaults.normalized(trimmed)
        guard !normalizedName.isEmpty else { return nil }

        var bestMatch: (item: ShoppingKnownItem, distance: Int)?

        for candidate in knownItems {
            let normalizedCandidate = ShoppingCategoryDefaults.normalized(candidate.name)
            guard !normalizedCandidate.isEmpty else { continue }

            if normalizedCandidate == normalizedName {
                return candidate
            }

            let distance = editDistance(normalizedName, normalizedCandidate)
            guard distance <= allowedDistance(for: normalizedName, and: normalizedCandidate) else { continue }

            if bestMatch == nil || distance < bestMatch!.distance {
                bestMatch = (candidate, distance)
            }
        }

        return bestMatch?.item
    }

    private static func allowedDistance(for lhs: String, and rhs: String) -> Int {
        guard lhs.first == rhs.first else { return 0 }

        let longest = max(lhs.count, rhs.count)
        if longest >= 9 { return 2 }
        if longest >= 6 { return 1 }
        return 0
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }

        var previousRow = Array(0...right.count)
        var currentRow = [Int](repeating: 0, count: right.count + 1)

        for leftIndex in 1...left.count {
            currentRow[0] = leftIndex
            for rightIndex in 1...right.count {
                let substitutionCost = left[leftIndex - 1] == right[rightIndex - 1] ? 0 : 1
                currentRow[rightIndex] = min(
                    previousRow[rightIndex] + 1,
                    currentRow[rightIndex - 1] + 1,
                    previousRow[rightIndex - 1] + substitutionCost
                )
            }
            previousRow = currentRow
        }

        return previousRow[right.count]
    }
}

nonisolated enum ShoppingKnownItemBuilder {
    static func build(
        items: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule],
        recipeNames: [String] = []
    ) -> [ShoppingKnownItem] {
        var seen = Set<String>()
        var known: [ShoppingKnownItem] = []

        func add(_ name: String, unit: String?) {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { return }
            guard seen.insert(ShoppingCategoryDefaults.normalized(trimmedName)).inserted else { return }

            let trimmedUnit = unit?.trimmingCharacters(in: .whitespacesAndNewlines)
            let preferredUnit = (trimmedUnit?.isEmpty == false && trimmedUnit != ShoppingUnit.defaultUnit)
                ? trimmedUnit
                : nil
            known.append(ShoppingKnownItem(name: trimmedName, preferredUnit: preferredUnit))
        }

        for item in items {
            add(item.name, unit: item.unit)
        }
        for rule in categoryRules {
            add(rule.displayName, unit: rule.preferredUnit)
        }
        for name in recipeNames {
            add(name, unit: nil)
        }

        return known
    }
}
