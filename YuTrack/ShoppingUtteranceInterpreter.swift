import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

nonisolated enum ShoppingUtteranceInterpreter {
    static func interpret(
        _ transcript: String,
        knownNames: [String] = []
    ) async -> [ShoppingItemParser.Result] {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let ruleBased = ShoppingItemParser.parseList(trimmed)

        guard needsModelRescue(ruleBased),
              let modelBased = await modelInterpretation(of: trimmed, wordCount: wordCount(of: trimmed)),
              !modelBased.isEmpty,
              modelBased.count >= ruleBased.count else {
            return applyKnownNames(to: ruleBased, knownNames: knownNames)
        }

        return applyKnownNames(to: modelBased, knownNames: knownNames)
    }

    private static func applyKnownNames(
        to items: [ShoppingItemParser.Result],
        knownNames: [String]
    ) -> [ShoppingItemParser.Result] {
        guard !knownNames.isEmpty else { return items }

        return items.map { item in
            ShoppingItemParser.Result(
                name: ShoppingNameCorrector.correct(item.name, using: knownNames),
                quantity: item.quantity,
                unit: item.unit
            )
        }
    }

    private static func needsModelRescue(_ items: [ShoppingItemParser.Result]) -> Bool {
        guard !items.isEmpty else { return true }

        return items.contains { item in
            let words = item.name.split(separator: " ")
            return words.count > 3 || words.contains { ShoppingItemParser.isQuantityWord(String($0)) }
        }
    }

    private static func wordCount(of transcript: String) -> Int {
        transcript
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .count
    }

    private static func normalize(
        _ items: [(name: String, quantity: Double, unit: String)],
        wordCount: Int
    ) -> [ShoppingItemParser.Result]? {
        let cleaned = items.compactMap { item -> ShoppingItemParser.Result? in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return ShoppingItemParser.Result(
                name: name,
                quantity: item.quantity.isFinite ? max(item.quantity, 0.1) : 1,
                unit: ShoppingUnit.canonical(item.unit)
            )
        }

        guard !cleaned.isEmpty, cleaned.count <= max(wordCount, 1) else { return nil }
        return cleaned
    }

    #if canImport(FoundationModels)
    private static let instructions = """
    Du zerlegst eine diktierte deutsche Einkaufsliste in einzelne Artikel.
    Für jeden Artikel gibst du Name, Menge und Einheit an.

    Regeln:
    - Eine Mengenangabe gehört zu dem Artikel, der direkt danach genannt wird
      ("dreimal Lachs" = Lachs, Menge 3).
    - Steht die Menge hinter dem Artikel und danach kommt nichts mehr, gehört sie zu
      diesem Artikel ("Gurken 3 Stück" = Gurken, Menge 3, Einheit Stück).
    - Ohne genannte Menge ist die Menge 1 und die Einheit "Stück".
    - Der Name enthält weder Menge noch Einheit und steht im Singular oder Plural,
      genau wie gesprochen.
    - Ein Zeilenumbruch im Text markiert eine Sprechpause. Ein Artikel geht nie über
      eine Pause hinweg, außer der Teil davor ergibt für sich keinen Artikel.
    - Erfinde keine Artikel. Gib nur zurück, was tatsächlich genannt wurde.
      Verwende jede genannte Menge genau einmal.
    """

    private static func modelInterpretation(
        of transcript: String,
        wordCount: Int
    ) async -> [ShoppingItemParser.Result]? {
        guard SystemLanguageModel.default.isAvailable else { return nil }

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: transcript,
                generating: DictatedShoppingList.self
            )
            return normalize(
                response.content.items.map { ($0.name, $0.quantity, $0.unit) },
                wordCount: wordCount
            )
        } catch {
            return nil
        }
    }
    #else
    private static func modelInterpretation(
        of transcript: String,
        wordCount: Int
    ) async -> [ShoppingItemParser.Result]? {
        nil
    }
    #endif
}

#if canImport(FoundationModels)
@Generable
private struct DictatedShoppingItem {
    @Guide(description: "Name des Lebensmittels, ohne Mengenangabe und ohne Einheit")
    var name: String

    @Guide(description: "Genannte Menge als Zahl. Wurde keine genannt: 1")
    var quantity: Double

    @Guide(description: "Genannte Einheit, etwa Stück, g, kg, ml, l, Packung, Glas, Dose, Flasche, Bund. Wurde keine genannt: Stück")
    var unit: String
}

@Generable
private struct DictatedShoppingList {
    @Guide(description: "Alle genannten Artikel in der Reihenfolge der Nennung")
    var items: [DictatedShoppingItem]
}
#endif
