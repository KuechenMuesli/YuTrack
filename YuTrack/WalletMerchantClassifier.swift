import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

// Die Kategorie fuer einen Haendler, den weder eine Regel noch die Historie kennt. Drei Stufen,
// jede nur, wenn die davor nichts ergab:
//   1. Das eingebaute Haendlerwissen (`WalletMerchantKnowledge`), abgebildet auf die vorhandenen
//      Kategorien -- sofort und ohne Modell.
//   2. Das On-Device-Modell, wie beim Einkauf -- mit kurzer Frist, denn die Automation laeuft im
//      Hintergrund mit knappem Zeitbudget.
//   3. Die Aehnlichkeit zwischen Haendlername und Kategorienamen ueber Wortvektoren.
// Zurueck kommt immer die beste vorhandene Kategorie ausser "Sonstiges" -- eine Wallet-Buchung
// steht ohnehin "zu prüfen", und eine Vermutung ist dort billiger als ein Rueckfall.
enum WalletMerchantClassifier {
    static func classify(merchant: String, categoryNames: [String], fallback: String?) async -> String? {
        let embedding = ShoppingCategoryEmbedding.best()
        let similarity: WalletCategoryRanker.Similarity = { hint, category in
            guard let embedding else { return 0 }
            let distance = embedding.distance(between: hint, and: category)
            return distance.isFinite ? 1 - distance : 0
        }

        if let kind = WalletMerchantKnowledge.kind(forMerchant: merchant) {
            return WalletCategoryRanker.bestCategory(
                hints: kind.categoryHints,
                categories: categoryNames,
                fallback: fallback,
                similarity: similarity
            )
        }

        if let modelCategory = await classifyWithModel(merchant: merchant, categoryNames: categoryNames, fallback: fallback),
           modelCategory != fallback {
            return modelCategory
        }

        guard embedding != nil else { return fallback }
        return WalletCategoryRanker.bestCategory(
            hints: [merchant],
            categories: categoryNames,
            fallback: fallback,
            similarity: similarity
        )
    }

    private static let modelTimeout: Duration = .seconds(6)

    private static func classifyWithModel(merchant: String, categoryNames: [String], fallback: String?) async -> String? {
        #if canImport(FoundationModels)
        guard #available(iOS 18.0, *) else { return nil }
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }

        let allowedCategories = categoryNames.joined(separator: "\n- ")
        let instructions = """
        Du ordnest den Namen eines Geschäfts oder Händlers, bei dem jemand mit Karte bezahlt hat, genau einer vorhandenen Ausgabenkategorie zu.
        Antworte ausschließlich mit einem exakten Kategorienamen aus der Liste. Wähle die plausibelste Kategorie, auch wenn sie nur ungefähr passt.
        """
        let prompt = """
        Händler: \(merchant)

        Vorhandene Kategorien:
        - \(allowedCategories)
        """

        return await withTimeout(modelTimeout) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: prompt)
                let answer = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if categoryNames.contains(answer) { return answer }
                return categoryNames.first { answer.localizedCaseInsensitiveContains($0) }
                    ?? categoryNames.first { $0.localizedCaseInsensitiveContains(answer) }
            } catch {
                return nil
            }
        }
        #else
        return nil
        #endif
    }

    // Die Automation hat Sekunden, nicht Minuten: dauert das Modell zu lange, geht es ohne weiter.
    private static func withTimeout<T: Sendable>(_ timeout: Duration, _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
