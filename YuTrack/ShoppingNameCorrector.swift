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
    private static let minimumRemainderLength = 3

    static func match(
        for name: String,
        in knownItems: [ShoppingKnownItem],
        language: ShoppingVoiceLanguage = .current
    ) -> ShoppingKnownItem? {
        if let direct = directMatch(for: name, in: knownItems) { return direct }

        // Siri verklebt ein vorangestelltes Kommando mit dem Artikel: aus "setz Brot" wird ein
        // einziges Wort "Setzbrot". Getrennt raeumt der Parser das Kommando weg, verklebt bleibt
        // es stehen. Abgeschnitten wird nur, wenn der Rest wirklich ein bekannter Artikel ist --
        // sonst verloere "Packung" ihren Anfang.
        for remainder in remaindersWithoutLeadingCommand(of: name, language: language) {
            if let match = directMatch(for: remainder, in: knownItems) { return match }
        }
        return nil
    }

    // Laengstes Kommando zuerst, damit "setze" nicht schon an "setz" haengen bleibt und mit dem
    // Rest "e..." danebengreift.
    private static func remaindersWithoutLeadingCommand(
        of name: String,
        language: ShoppingVoiceLanguage
    ) -> [String] {
        let normalizedName = ShoppingCategoryDefaults.normalized(name)
        guard !normalizedName.isEmpty, !normalizedName.contains(" ") else { return [] }

        return language.leadingCommandWords
            .map(ShoppingCategoryDefaults.normalized)
            .filter { !$0.isEmpty && normalizedName.hasPrefix($0) }
            .sorted { $0.count > $1.count }
            .map { String(normalizedName.dropFirst($0.count)) }
            .filter { $0.count >= minimumRemainderLength }
    }

    private static func directMatch(for name: String, in knownItems: [ShoppingKnownItem]) -> ShoppingKnownItem? {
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

nonisolated enum ShoppingKnownItemSegmenter {
    private static let maximumTokensPerItem = 5

    static func segments(in name: String, knownItems: [ShoppingKnownItem]) -> [String] {
        let tokens = name
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard tokens.count > 1, !knownItems.isEmpty else { return [name] }

        var lookup = Set<String>()
        var longestKnown = 1
        for item in knownItems {
            let normalized = ShoppingCategoryDefaults.normalized(item.name)
            guard !normalized.isEmpty else { continue }
            lookup.insert(normalized)
            longestKnown = max(longestKnown, normalized.split(separator: " ").count)
        }
        guard !lookup.isEmpty else { return [name] }

        let window = min(longestKnown, maximumTokensPerItem)
        var segments: [String] = []
        var buffer: [String] = []
        var index = 0

        while index < tokens.count {
            // Only a still-empty buffer may start a new item. Without that guard "Snack Tomaten"
            // splits into "Snack" + "Tomaten" as soon as "Tomaten" alone is known -- the exact
            // regression this segmenter replaced. Longest match first keeps "Snack Tomaten" whole
            // when it is known itself.
            if buffer.isEmpty,
               let length = matchLength(in: tokens, at: index, window: window, lookup: lookup) {
                segments.append(tokens[index..<index + length].joined(separator: " "))
                index += length
                continue
            }

            buffer.append(tokens[index])
            index += 1
        }

        if !buffer.isEmpty {
            segments.append(buffer.joined(separator: " "))
        }

        return segments.count > 1 ? segments : [name]
    }

    private static func matchLength(
        in tokens: [String],
        at index: Int,
        window: Int,
        lookup: Set<String>
    ) -> Int? {
        let maximum = min(window, tokens.count - index)
        guard maximum > 0 else { return nil }

        for length in stride(from: maximum, through: 1, by: -1) {
            let candidate = tokens[index..<index + length].joined(separator: " ")
            if lookup.contains(ShoppingCategoryDefaults.normalized(candidate)) {
                return length
            }
        }
        return nil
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

    // Both the recognizer's contextualStrings and the model prompt are capped. Multi-word names are
    // what neither can guess on its own, so they get the budget first.
    static func prioritized(_ knownItems: [ShoppingKnownItem]) -> [ShoppingKnownItem] {
        func isMultiWord(_ name: String) -> Bool {
            ShoppingCategoryDefaults.normalized(name).contains(" ")
        }

        return knownItems.filter { isMultiWord($0.name) } + knownItems.filter { !isMultiWord($0.name) }
    }
}
