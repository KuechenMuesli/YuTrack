import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

nonisolated enum ShoppingUtteranceInterpreter {
    static func interpret(
        _ transcript: String,
        knownItems: [ShoppingKnownItem] = []
    ) async -> [ShoppingItemParser.Result] {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if let segments = await modelSegments(of: trimmed, knownItems: knownItems) {
            let items = segments
                .map(ShoppingItemParser.parse)
                .filter { !$0.name.isEmpty }

            if !items.isEmpty {
                return applyKnownItems(to: items, knownItems: knownItems)
            }
        }

        return applyKnownItems(
            to: splitAtKnownItems(ShoppingItemParser.parseList(trimmed), knownItems: knownItems),
            knownItems: knownItems
        )
    }

    // Deliberately only on the rule path. The model's own segmentation must never be taken apart
    // again -- see the "Segmentierung des Modells" note in CLAUDE.md.
    private static func splitAtKnownItems(
        _ items: [ShoppingItemParser.Result],
        knownItems: [ShoppingKnownItem]
    ) -> [ShoppingItemParser.Result] {
        guard !knownItems.isEmpty else { return items }

        return items.flatMap { item -> [ShoppingItemParser.Result] in
            let segments = ShoppingKnownItemSegmenter.segments(in: item.name, knownItems: knownItems)
            guard segments.count > 1 else { return [item] }

            let carrier = item.unitFollowsName ? segments.count - 1 : 0

            return segments.enumerated().map { index, segment in
                index == carrier
                    ? ShoppingItemParser.Result(name: segment, quantity: item.quantity, unit: item.unit)
                    : ShoppingItemParser.Result(name: segment, quantity: 1, unit: ShoppingUnit.defaultUnit)
            }
        }
    }

    private static func shouldAskModel(_ transcript: String) -> Bool {
        guard comparableWords(in: transcript).count > 2 else { return false }
        return !hasExplicitSeparators(transcript)
    }

    private static func hasExplicitSeparators(_ transcript: String) -> Bool {
        if transcript.contains(where: \.isNewline) || transcript.contains(";") { return true }

        let characters = Array(transcript)
        for index in characters.indices where characters[index] == "," {
            let previous = index > 0 ? characters[index - 1] : nil
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if !(previous?.isNumber == true && next?.isNumber == true) { return true }
        }
        return false
    }

    private static func comparableWords(in text: String) -> [String] {
        text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .filter { !ShoppingItemParser.isFillerWord($0) }
            .map { ShoppingCategoryDefaults.normalized($0) }
            .filter { !$0.isEmpty }
    }

    private static func verifiedSegments(_ segments: [String], matching transcript: String) -> [String]? {
        let cleaned = segments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return nil }

        let expected = comparableWords(in: transcript)
        let produced = cleaned.flatMap { comparableWords(in: $0) }
        guard expected == produced else { return nil }

        // A segment made purely of units or numbers ("Dose") is never an article. The whole answer
        // is discarded rather than patched -- the rule path plus known items segments it better.
        guard cleaned.allSatisfy(ShoppingItemParser.containsNameToken) else { return nil }

        return cleaned
    }

    private static func applyKnownItems(
        to items: [ShoppingItemParser.Result],
        knownItems: [ShoppingKnownItem]
    ) -> [ShoppingItemParser.Result] {
        guard !knownItems.isEmpty else { return items }

        return items.map { item in
            guard let match = ShoppingNameCorrector.match(for: item.name, in: knownItems) else {
                return item
            }

            let usesDefaultUnit = item.unit == ShoppingUnit.defaultUnit
            let learnedUnit = match.preferredUnit.flatMap { $0.isEmpty ? nil : $0 }

            return ShoppingItemParser.Result(
                name: match.name,
                quantity: item.quantity,
                unit: usesDefaultUnit ? (learnedUnit ?? item.unit) : item.unit
            )
        }
    }

    #if canImport(FoundationModels)
    private static func instructions(knownItems: [ShoppingKnownItem]) -> String {
        let vocabulary = ShoppingKnownItemBuilder.prioritized(knownItems)
            .prefix(60)
            .map(\.name)
            .joined(separator: ", ")

        let vocabularyHint = vocabulary.isEmpty ? "" : """


        Diese Artikel kauft der Nutzer regelmäßig. Erkenne sie als eigenständige Artikel und
        zerteile sie nicht:
        \(vocabulary)
        """

        return """
    Du zerlegst eine diktierte deutsche Einkaufsliste in einzelne Artikel.

    Gib die Wörter unverändert und in derselben Reihenfolge zurück, nur aufgeteilt.
    Füge nichts hinzu, lass nichts weg, formuliere nichts um.

    Regeln:
    - Mehrteilige Produktnamen bleiben zusammen: "Snack Tomaten", "Griechischer Joghurt",
      "Coca Cola", "Kleine Tomaten".
    - Eine Mengenangabe gehört zu dem Artikel, den sie bezeichnet: "dreimal Bier",
      "eine Gurke", "zwei Kilo Hackfleisch".
    - Ein Zusatz mit Präposition gehört zum Artikel davor: "Snacks für Alicia".

    Beispiel:
    Eingabe: Snack Tomaten eine Gurke dreimal Bier
    Ausgabe: ["Snack Tomaten", "eine Gurke", "dreimal Bier"]
    """ + vocabularyHint
    }

    private static func modelSegments(
        of transcript: String,
        knownItems: [ShoppingKnownItem]
    ) async -> [String]? {
        guard shouldAskModel(transcript), SystemLanguageModel.default.isAvailable else { return nil }

        do {
            let session = LanguageModelSession(instructions: instructions(knownItems: knownItems))
            let response = try await session.respond(
                to: transcript,
                generating: SegmentedShoppingList.self
            )
            return verifiedSegments(response.content.items, matching: transcript)
        } catch {
            return nil
        }
    }
    #else
    private static func modelSegments(
        of transcript: String,
        knownItems: [ShoppingKnownItem]
    ) async -> [String]? {
        nil
    }
    #endif
}

#if canImport(FoundationModels)
@Generable
private struct SegmentedShoppingList {
    @Guide(description: "Die Artikel in der Reihenfolge der Nennung, jeder als zusammenhängende Wortfolge aus dem Originaltext")
    var items: [String]
}
#endif
