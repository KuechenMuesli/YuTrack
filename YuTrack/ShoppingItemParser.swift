import Foundation

nonisolated struct ShoppingItemParser {
    struct Result: Equatable, Identifiable {
        let id = UUID()
        var name: String
        var quantity: Double
        var unit: String
        var unitFollowsName: Bool = false

        static func == (lhs: Result, rhs: Result) -> Bool {
            lhs.name == rhs.name && lhs.quantity == rhs.quantity && lhs.unit == rhs.unit
        }
    }

    private static let tokenTrimCharacters = CharacterSet(charactersIn: ".,;:!?-–—•*‣▪◦>»")

    static func parseList(_ text: String, language: ShoppingVoiceLanguage = .current) -> [Result] {
        var results: [Result] = []
        var pendingFragment = ""

        for fragment in separatedFragments(in: text, language: language) {
            let combined = pendingFragment.isEmpty ? fragment : pendingFragment + " " + fragment
            let items = itemGroups(in: tokens(in: combined, language: language), language: language)
                .map { parse(tokens: $0, language: language) }
                .filter { !$0.name.isEmpty }

            if items.isEmpty {
                pendingFragment = combined
            } else {
                results.append(contentsOf: items)
                pendingFragment = ""
            }
        }

        return results
    }

    static func isQuantityWord(_ token: String, language: ShoppingVoiceLanguage = .current) -> Bool {
        number(from: token, language: language) != nil
    }

    static func isFillerWord(_ token: String, language: ShoppingVoiceLanguage = .current) -> Bool {
        language.noiseWords.contains(normalized(token))
    }

    static func containsNameToken(_ text: String, language: ShoppingVoiceLanguage = .current) -> Bool {
        tokens(in: text, language: language).contains { isNameToken($0, language: language) }
    }

    static func parse(_ line: String, language: ShoppingVoiceLanguage = .current) -> Result {
        parse(tokens: tokens(in: line, language: language), language: language)
    }

    private static func tokens(in line: String, language: ShoppingVoiceLanguage) -> [String] {
        var tokens = mergeMultiplierWords(
            mergeCompoundUnits(
                line
                    .components(separatedBy: .whitespacesAndNewlines)
                    .flatMap { splitGluedQuantity($0, language: language) }
                    .map { $0.trimmingCharacters(in: Self.tokenTrimCharacters) }
                    .filter { !$0.isEmpty },
                language: language
            ),
            language: language
        )

        while let first = tokens.first,
              language.noiseWords.contains(normalized(first))
                  || language.leadingCommandWords.contains(normalized(first)) {
            tokens.removeFirst()
        }

        return tokens
    }

    private static func mergeCompoundUnits(_ tokens: [String], language: ShoppingVoiceLanguage) -> [String] {
        var merged: [String] = []
        var index = 0

        while index < tokens.count {
            if index + 1 < tokens.count,
               let compound = ShoppingUnit.compoundUnit(tokens[index], tokens[index + 1], language: language) {
                merged.append(compound)
                index += 2
                continue
            }

            merged.append(tokens[index])
            index += 1
        }

        return merged
    }

    private static func mergeMultiplierWords(_ tokens: [String], language: ShoppingVoiceLanguage) -> [String] {
        var merged: [String] = []
        var index = 0

        while index < tokens.count {
            let token = tokens[index]
            merged.append(token)

            if number(from: token, language: language) != nil,
               index + 1 < tokens.count,
               language.multiplierWords.contains(normalized(tokens[index + 1])) {
                index += 2
                continue
            }

            index += 1
        }

        return merged
    }

    private static func itemGroups(in tokens: [String], language: ShoppingVoiceLanguage) -> [[String]] {
        var groups: [[String]] = []
        var current: [String] = []

        for index in tokens.indices {
            let token = tokens[index]
            let startsQuantityGroup = number(from: token, language: language) != nil
                && current.contains { isNameToken($0, language: language) }
                && !isTrailingQuantity(tokens, startingAt: index, language: language)

            if startsQuantityGroup {
                groups.append(current)
                current = [token]
            } else {
                current.append(token)
            }
        }

        if !current.isEmpty {
            groups.append(current)
        }

        return groups
    }

    private static func isNameToken(_ token: String, language: ShoppingVoiceLanguage) -> Bool {
        number(from: token, language: language) == nil
            && ShoppingUnit.recognizedUnit(token, language: language) == nil
    }

    private static func isTrailingQuantity(
        _ tokens: [String],
        startingAt index: Int,
        language: ShoppingVoiceLanguage
    ) -> Bool {
        switch tokens.count - index {
        case 1: true
        case 2: ShoppingUnit.recognizedUnit(tokens[index + 1], language: language) != nil
        default: false
        }
    }

    private static func parse(tokens rawTokens: [String], language: ShoppingVoiceLanguage) -> Result {
        var tokens = rawTokens

        guard !tokens.isEmpty else {
            return Result(name: "", quantity: 1, unit: ShoppingUnit.defaultUnit)
        }

        var quantity: Double?
        var unit: String?
        var unitFollowsName = false

        if let leadingQuantity = number(from: tokens[0], language: language) {
            quantity = leadingQuantity
            tokens.removeFirst()
            if let next = tokens.first, language.fractionWords.contains(normalized(next)) {
                quantity = leadingQuantity * 0.5
                tokens.removeFirst()
            }
            // "half a cucumber": im Englischen steht der unbestimmte Artikel zwischen Menge und
            // Name und ist dort keine zweite Mengenangabe.
            if tokens.count > 1,
               let next = tokens.first,
               language.articleWords.contains(normalized(next)) {
                tokens.removeFirst()
            }
            if let first = tokens.first, let recognized = ShoppingUnit.recognizedUnit(first, language: language) {
                unit = recognized
                tokens.removeFirst()
            }
            // "two cans of beer": das Bindewort steht zwischen Einheit und Name und gehoert in
            // keinen von beiden.
            if let next = tokens.first, language.unitConnectorWords.contains(normalized(next)) {
                tokens.removeFirst()
            }
        } else if tokens.count >= 2,
                  let trailingUnit = ShoppingUnit.recognizedUnit(tokens[tokens.count - 1], language: language),
                  let trailingQuantity = number(from: tokens[tokens.count - 2], language: language) {
            quantity = trailingQuantity
            unit = trailingUnit
            unitFollowsName = true
            tokens.removeLast(2)
        } else if tokens.count >= 2, let trailingQuantity = number(from: tokens[tokens.count - 1], language: language) {
            quantity = trailingQuantity
            unitFollowsName = true
            tokens.removeLast()
        } else if tokens.count >= 3,
                  let trailingUnit = ShoppingUnit.recognizedUnit(tokens[tokens.count - 1], language: language) {
            // "Kleine Pringles Dose" -> 1 Dose "Kleine Pringles". Only from three tokens up: with a
            // single name token left it is far more likely a compound name ("Schoko Riegel").
            unit = trailingUnit
            unitFollowsName = true
            tokens.removeLast()
        }

        let name = tokens
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return Result(
            name: name,
            quantity: max(quantity ?? 1, 0.1),
            unit: unit ?? ShoppingUnit.defaultUnit,
            unitFollowsName: unitFollowsName
        )
    }

    private static func separatedFragments(in text: String, language: ShoppingVoiceLanguage) -> [String] {
        var fragments: [String] = []

        for rawFragment in splitOnItemSeparators(text) {
            var buffer: [String] = []

            for word in rawFragment.components(separatedBy: .whitespaces) where !word.isEmpty {
                if language.conjunctions.contains(normalized(word)), !buffer.isEmpty {
                    fragments.append(buffer.joined(separator: " "))
                    buffer = []
                    continue
                }
                buffer.append(word)
            }

            if !buffer.isEmpty {
                fragments.append(buffer.joined(separator: " "))
            }
        }

        return fragments.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func splitOnItemSeparators(_ text: String) -> [String] {
        var fragments: [String] = []
        var current = ""
        let characters = Array(text)

        for index in characters.indices {
            let character = characters[index]

            if character == ";" || character.isNewline {
                fragments.append(current)
                current = ""
                continue
            }

            if character == "," {
                let previous = index > characters.startIndex ? characters[index - 1] : nil
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let isDecimalSeparator = previous?.isNumber == true && next?.isNumber == true
                if !isDecimalSeparator {
                    fragments.append(current)
                    current = ""
                    continue
                }
            }

            current.append(character)
        }

        fragments.append(current)
        return fragments
    }

    private static func splitGluedQuantity(_ token: String, language: ShoppingVoiceLanguage) -> [String] {
        // \p{L} statt einer Buchstabenliste: jede weitere Sprache bringt ihr Alphabet selbst mit.
        let pattern = #"^([0-9]+(?:[.,][0-9]+)?)(\p{L}+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)),
              let numberRange = Range(match.range(at: 1), in: token),
              let unitRange = Range(match.range(at: 2), in: token),
              ShoppingUnit.recognizedUnit(String(token[unitRange]), language: language) != nil else {
            return [token]
        }
        return [String(token[numberRange]), String(token[unitRange])]
    }

    private static func number(from token: String, language: ShoppingVoiceLanguage) -> Double? {
        let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "x×"))
        if let value = Double(cleaned.replacingOccurrences(of: ",", with: ".")), value > 0 {
            return value
        }
        return language.numberWords[normalized(token)]
    }

    private static func normalized(_ value: String) -> String {
        value.localizedLowercase
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }
}
