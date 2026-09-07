import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

nonisolated struct ReceiptSuggestion: Sendable {
    let merchant: String?
    let amount: Double?
    let categoryName: String?
    let shouldRememberCategory: Bool

    var title: String? {
        guard let merchant, !merchant.isEmpty else { return nil }
        return String(localized: "Einkauf bei \(merchant)")
    }
}

nonisolated enum ReceiptInterpreter {
    static let fallbackCategoryName = "Sonstiges"

    static func interpret(
        text: String,
        categoryNames: [String],
        knownMerchants: [ReceiptKnownMerchant]
    ) async -> ReceiptSuggestion {
        let scan = ReceiptParser.parse(text)
        // Der Markenname im Text schlaegt den Bon-Kopf: digitale Bons fuehren dort oft nur die
        // Adresse, aus der sonst ein Haendler namens "Eschengraben 47" wird.
        let textMatch = ReceiptMerchantCategories.match(inReceiptText: text)
        let merchant: String?
        if let textMatch {
            merchant = textMatch.displayName
        } else if let refined = await refinedMerchant(scan.merchant, in: text) {
            merchant = refined
        } else {
            merchant = scan.merchant
        }

        // Auch ohne erkannten Haendler sagt der Bon oft, um was fuer ein Geschaeft es sich
        // handelt. Die Branche ist dann das Einzige, was zwischen der richtigen Kategorie und
        // dem Rueckfall auf die meistgenutzte steht.
        let branchCategory = ReceiptMerchantCategories.categoryName(inReceiptText: text, in: categoryNames)

        guard let merchant, !merchant.isEmpty else {
            return ReceiptSuggestion(
                merchant: nil,
                amount: scan.amount,
                categoryName: branchCategory,
                shouldRememberCategory: false
            )
        }

        let key = ReceiptParser.merchantKey(merchant)

        let learned = knownMerchants.first {
            $0.normalizedName == key && categoryNames.contains($0.categoryName)
        }

        // Eine vom Nutzer bestaetigte Zuordnung gilt immer -- auch wenn sie der Tabelle widerspricht.
        if let learned, learned.isConfirmed {
            return ReceiptSuggestion(
                merchant: learned.displayName,
                amount: scan.amount,
                categoryName: learned.categoryName,
                shouldRememberCategory: false
            )
        }

        // Bekannte Haendler entscheidet die Tabelle, nicht das Modell: dessen Antwort laesst sich
        // nur gegen die Kategorieliste pruefen, nicht auf Plausibilitaet -- "Rewe" ist so schon als
        // "Fitness" durchgegangen und wurde als unbestaetigte Regel gespeichert.
        let tableCategory = textMatch.flatMap {
            ReceiptMerchantCategories.categoryName(for: $0.kind, in: categoryNames)
        } ?? ReceiptMerchantCategories.categoryName(forMerchant: merchant, in: categoryNames)

        if let tableCategory {
            return ReceiptSuggestion(
                merchant: merchant,
                amount: scan.amount,
                categoryName: tableCategory,
                shouldRememberCategory: false
            )
        }

        if let learned {
            return ReceiptSuggestion(
                merchant: learned.displayName,
                amount: scan.amount,
                categoryName: learned.categoryName,
                shouldRememberCategory: false
            )
        }

        // Vor dem Modell: die Branche steht im Bon selbst und ist nachpruefbar, waehrend das
        // Modell nur den Haendlernamen zu sehen bekaeme -- und der ist bei einem unbekannten
        // Laden oft nur eine Adresse.
        if let branchCategory {
            return ReceiptSuggestion(
                merchant: merchant,
                amount: scan.amount,
                categoryName: branchCategory,
                shouldRememberCategory: false
            )
        }

        let fallback = categoryNames.first { $0 == fallbackCategoryName } ?? categoryNames.first

        guard let modelCategory = await classify(merchant: merchant, receiptText: text, categoryNames: categoryNames) else {
            return ReceiptSuggestion(
                merchant: merchant,
                amount: scan.amount,
                categoryName: fallback,
                shouldRememberCategory: false
            )
        }

        return ReceiptSuggestion(
            merchant: merchant,
            amount: scan.amount,
            categoryName: modelCategory,
            shouldRememberCategory: false
        )
    }

    #if canImport(FoundationModels)
    private static func refinedMerchant(_ candidate: String?, in text: String) async -> String? {
        guard let candidate, !candidate.isEmpty, SystemLanguageModel.default.isAvailable else { return nil }

        let instructions = """
        Du erkennst den Namen des Geschaefts oder Restaurants auf einem Kassenbon.
        Antworte ausschliesslich mit dem gelaeufigen Markennamen, ohne Rechtsform,
        ohne Filialnummer, ohne Adresse. Zum Beispiel "Rewe", "Edeka", "McDonald's",
        "Shell". Wenn du dir nicht sicher bist, wiederhole den Vorschlag unveraendert.
        """
        let prompt = """
        Vorschlag aus dem Bon-Kopf: \(candidate)

        Anfang des Bons:
        \(text.prefix(400))
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            let name = response.content
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\".,"))

            return verified(name, against: text, candidate: candidate)
        } catch {
            return nil
        }
    }

    // Der Bontext gehoert in den Prompt, nicht nur der Haendlername: bei einem unbekannten Laden
    // ist der Name wenig mehr als eine Adresse, waehrend die Positionen darunter eindeutig sagen,
    // was gekauft wurde.
    private static func classify(merchant: String, receiptText: String, categoryNames: [String]) async -> String? {
        guard !categoryNames.isEmpty, SystemLanguageModel.default.isAvailable else { return nil }

        let allowed = categoryNames.joined(separator: "\n- ")
        let fallback = categoryNames.first { $0 == fallbackCategoryName } ?? categoryNames[0]
        let instructions = """
        Du ordnest eine Ausgabe bei einem Geschaeft genau einer vorhandenen Kategorie zu.
        Stuetze dich auf den Namen des Geschaefts und auf die gekauften Posten.
        Antworte ausschliesslich mit einem exakten Kategorienamen aus der Liste.
        Wenn keine Kategorie eindeutig passt, antworte mit \(fallback).
        """
        let prompt = """
        Geschaeft: \(merchant)

        Bon:
        \(receiptText.prefix(600))

        Vorhandene Kategorien:
        - \(allowed)
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            let name = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return categoryNames.contains(name) ? name : nil
        } catch {
            return nil
        }
    }
    #else
    private static func refinedMerchant(_ candidate: String?, in text: String) async -> String? { nil }
    private static func classify(merchant: String, receiptText: String, categoryNames: [String]) async -> String? { nil }
    #endif

    // Der Name muss im erkannten Bontext vorkommen. Damit faellt jede Erfindung des
    // Modells heraus, waehrend ein echtes Kuerzen von "REWE Markt GmbH" auf "Rewe"
    // durchgeht -- pruefbar zu machen, was das Modell tut, ist hier der ganze Punkt.
    static func verified(_ name: String, against text: String, candidate: String) -> String? {
        guard !name.isEmpty, name.count <= 40 else { return nil }

        let key = ReceiptParser.merchantKey(name)
        guard !key.isEmpty else { return nil }

        let haystack = ReceiptParser.merchantKey(text)
        let candidateKey = ReceiptParser.merchantKey(candidate)

        guard haystack.contains(key) || candidateKey.contains(key) else { return nil }
        return name
    }
}
