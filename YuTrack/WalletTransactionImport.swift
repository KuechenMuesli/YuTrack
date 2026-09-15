import Foundation

// Was aus einer Apple-Pay-Zahlung eine Buchung macht. Die Kurzbefehle-Automation "Transaktion"
// liefert Haendler, Karte und den Betrag -- letzteren als **Text** in der Schreibweise des
// Geraets ("12,34 €", "€12.34", "1.234,56 €"). Alles hier ist rein und laeuft per
// `swift WalletTransactionImport.swift` gegen Beispiele; der Intent daneben nimmt nur die
// Ergebnisse entgegen.
nonisolated enum WalletAmountParser {
    struct Parsed: Equatable {
        var amount: Double
        var isNegative: Bool
    }

    // Die letzte von Punkt oder Komma gilt als Dezimaltrenner, wenn danach hoechstens zwei
    // Ziffern stehen -- so lesen sich "1.234,56" und "1,234.56" beide richtig, und "1.234" ohne
    // Nachkommastellen bleibt eine Tausendergruppe.
    static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isNegative = trimmed.hasPrefix("-") || trimmed.hasPrefix("−") || trimmed.hasPrefix("–")
            || trimmed.contains("(") || trimmed.lowercased().contains("refund") || trimmed.lowercased().contains("erstattung")

        var digitsAndSeparators = trimmed.filter { $0.isNumber || $0 == "." || $0 == "," }
        guard digitsAndSeparators.contains(where: \.isNumber) else { return nil }

        let separators = digitsAndSeparators.indices.filter { digitsAndSeparators[$0] == "." || digitsAndSeparators[$0] == "," }
        var decimalSeparator: Character?
        if let last = separators.last {
            let fractionDigits = digitsAndSeparators.distance(from: digitsAndSeparators.index(after: last), to: digitsAndSeparators.endIndex)
            let sameSeparatorCount = separators.filter { digitsAndSeparators[$0] == digitsAndSeparators[last] }.count
            if fractionDigits > 0 && fractionDigits <= 2 && sameSeparatorCount == 1 {
                decimalSeparator = digitsAndSeparators[last]
            }
        }

        var normalized = ""
        for character in digitsAndSeparators {
            if character.isNumber {
                normalized.append(character)
            } else if character == decimalSeparator {
                normalized.append(".")
            }
        }
        digitsAndSeparators = normalized

        guard let value = Double(digitsAndSeparators), value.isFinite, value > 0 else { return nil }
        return Parsed(amount: (value * 100).rounded() / 100, isNegative: isNegative)
    }
}

// Woher die Kategorie kommt, in dieser Reihenfolge: eine gelernte Haendlerregel (dieselben
// `ReceiptMerchantRule`s wie beim Bon-Scan -- der Schluessel kommt vom Aufrufer ueber
// `ReceiptParser.merchantKey`), sonst die juengste Buchung mit demselben Haendler, sonst der
// Rueckfall. Wer die erste Wallet-Buchung einmal umkategorisiert, hat damit alle folgenden
// desselben Haendlers richtig.
nonisolated enum WalletMerchantResolver {
    struct Previous {
        var title: String
        var category: String
        var date: Date
    }

    struct Rule {
        var key: String
        var category: String
        var isConfirmed: Bool
        var updatedAt: Date
    }

    static func category(fromRules rules: [Rule], key: String, availableCategories: [String]) -> String? {
        rules
            .filter { $0.key == key && availableCategories.contains($0.category) }
            .sorted { ($0.isConfirmed ? 1 : 0, $0.updatedAt) > ($1.isConfirmed ? 1 : 0, $1.updatedAt) }
            .first?
            .category
    }

    static func normalized(_ merchant: String) -> String {
        merchant
            .lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // Erst der ganze Name, dann das erste Wort ("REWE Markt GmbH" trifft "REWE City"). Das erste
    // Wort allein nur, wenn es mindestens vier Zeichen hat -- "DB" oder "H&M" traefen sonst zu viel.
    static func category(
        forMerchant merchant: String,
        previous: [Previous],
        availableCategories: [String],
        fallback: String?
    ) -> String? {
        let key = normalized(merchant)
        guard !key.isEmpty else { return fallback }
        let usable = previous
            .filter { availableCategories.contains($0.category) }
            .sorted { $0.date > $1.date }

        if let exact = usable.first(where: { normalized($0.title) == key }) {
            return exact.category
        }

        let firstWord = key.split(separator: " ").first.map(String.init) ?? key
        if firstWord.count >= 4,
           let related = usable.first(where: { normalized($0.title).split(separator: " ").first.map(String.init) == firstWord }) {
            return related.category
        }

        return fallback
    }

    static func fallbackCategory(from categories: [String]) -> String? {
        categories.first { normalized($0) == "sonstiges" } ?? categories.first
    }

    // Die Automation kann doppelt feuern; eine gleiche Buchung binnen zwei Minuten ist dieselbe
    // Zahlung, keine zweite.
    static func isDuplicate(
        merchant: String,
        amount: Double,
        date: Date,
        previous: [(title: String, amount: Double, date: Date)],
        window: TimeInterval = 120
    ) -> Bool {
        let key = normalized(merchant)
        return previous.contains {
            normalized($0.title) == key
                && abs($0.amount - amount) < 0.005
                && abs($0.date.timeIntervalSince(date)) <= window
        }
    }
}

// Der Text, unter dem die Buchung steht: der Haendler, gesaeubert um das, was Terminals
// anhaengen ("REWE SAGT DANKE. 4711", "Lidl sagt Danke", Filialnummern).
nonisolated enum WalletMerchantTitle {
    private static let noise = ["sagt danke", "says thank you", "vielen dank", "thank you", "dankt"]

    static func clean(_ merchant: String) -> String {
        var text = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        for phrase in noise {
            if let range = text.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive]) {
                text = String(text[..<range.lowerBound])
            }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .,-/*#").union(.whitespaces))
        return text.isEmpty ? merchant.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
}

// Welche der **vorhandenen** Kategorien einem Haendlernamen am naechsten kommt. Verglichen wird
// erst wortgleich, dann enthalten, dann ueber die Aehnlichkeit, die der Aufrufer mitbringt
// (Wortvektoren; im Test ein Stub). Genommen wird die beste Kategorie ausser dem Rueckfall, auch
// wenn sie nur wenig passt: eine falsche Vermutung kostet denselben Tipp wie "Sonstiges", eine
// richtige spart ihn. Kein eingebautes Haendlerwissen -- was die App ueber Haendler weiss, lernt
// sie vom Nutzer (`ReceiptMerchantRule`) oder aus seiner Historie.
nonisolated enum WalletCategoryRanker {
    typealias Similarity = (_ hint: String, _ category: String) -> Double

    static func bestCategory(
        hints: [String],
        categories: [String],
        fallback: String?,
        similarity: Similarity
    ) -> String? {
        let candidates = categories.filter { $0 != fallback }
        guard !candidates.isEmpty else { return fallback }

        var best: (name: String, score: Double)?
        for category in candidates {
            let score = hints.enumerated().map { index, hint in
                Self.score(hint: hint, category: category, similarity: similarity) - Double(index) * 0.05
            }.max() ?? 0
            if best == nil || score > best!.score {
                best = (category, score)
            }
        }
        return best?.name ?? fallback
    }

    static func score(hint: String, category: String, similarity: Similarity) -> Double {
        let normalizedHint = WalletMerchantResolver.normalized(hint)
        let normalizedCategory = WalletMerchantResolver.normalized(category)
        if normalizedHint == normalizedCategory { return 1 }
        if normalizedHint.count >= 4 && normalizedCategory.contains(normalizedHint) { return 0.9 }
        if normalizedCategory.count >= 4 && normalizedHint.contains(normalizedCategory) { return 0.85 }
        return max(0, min(0.8, similarity(hint, category)))
    }
}
