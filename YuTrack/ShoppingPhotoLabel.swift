import Foundation

// Aus dem Text auf einer Verpackung den Artikelnamen zu erraten, ist Ratearbeit -- deshalb liefert
// dieser Schritt **Kandidaten** in einer Reihenfolge, nicht ein Ergebnis. Die Entscheidung trifft
// der Nutzer im Pruef-Dialog; wie beim Diktat ist der Dialog Teil des Features, keine Bequemlichkeit.
//
// Der Name steht auf einer Verpackung fast immer in der groessten Schrift. Vision liefert die Hoehe
// jeder Zeile relativ zum Bild -- das ist das brauchbarste Signal, und es kommt ohne Weltwissen aus.
nonisolated struct ShoppingPhotoTextLine: Equatable, Sendable {
    let text: String
    // Hoehe der Zeile im Verhaeltnis zum Bild (0...1).
    let relativeHeight: Double
    let confidence: Double

    init(text: String, relativeHeight: Double, confidence: Double = 1) {
        self.text = text
        self.relativeHeight = relativeHeight
        self.confidence = confidence
    }
}

nonisolated enum ShoppingPhotoLabelReader {
    static func candidates(from lines: [ShoppingPhotoTextLine], limit: Int = 5) -> [String] {
        var seen = Set<String>()
        return lines
            .compactMap(cleaned)
            .filter { $0.score > 0 }
            .sorted { lhs, rhs in
                lhs.score == rhs.score
                    ? lhs.text.localizedStandardCompare(rhs.text) == .orderedAscending
                    : lhs.score > rhs.score
            }
            .filter { seen.insert($0.text.lowercased()).inserted }
            .prefix(limit)
            .map(\.text)
    }

    private struct Candidate {
        let text: String
        let score: Double
    }

    private static func cleaned(_ line: ShoppingPhotoTextLine) -> Candidate? {
        let trimmed = line.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?-–—*•"))

        guard trimmed.count >= 3, trimmed.count <= 40 else { return nil }
        guard trimmed.filter(\.isLetter).count >= 3 else { return nil }
        guard line.confidence >= minimumConfidence else { return nil }
        guard !isNoise(trimmed) else { return nil }

        // Die Schrifthoehe traegt die Entscheidung, die Zuversicht der Erkennung stuetzt sie nur.
        var score = line.relativeHeight * 100 + line.confidence

        // Eine Zeile in Grossbuchstaben ist auf einer Verpackung fast immer der Markenname.
        if isAllCaps(trimmed) { score += 0.5 }
        // Sehr lange Zeilen sind eher Werbetext als Name.
        if trimmed.count > 24 { score -= 0.5 }

        return Candidate(text: trimmed, score: score)
    }

    // Was auf jeder Verpackung steht und nie der Artikelname ist.
    private static func isNoise(_ text: String) -> Bool {
        let key = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        if key.range(of: "^[0-9.,x× ]+(g|kg|ml|l|cl|st|stk|stueck)?$", options: .regularExpression) != nil {
            return true
        }
        if noiseWords.contains(where: { key.contains($0) }) { return true }
        // Zutatenlisten und Naehrwerttabellen sind lang und voller Kommata.
        if text.count > 30, text.filter({ $0 == "," }).count >= 2 { return true }

        let digits = text.filter(\.isNumber).count
        return digits > text.count / 2
    }

    private static func isAllCaps(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard letters.count >= 3 else { return false }
        return letters.allSatisfy { $0.isUppercase }
    }

    private static let noiseWords = [
        "zutaten", "naehrwert", "nahrwert", "durchschnittlich", "mindestens haltbar",
        "haltbar bis", "kuehl", "aufbewahren", "hergestellt", "vertrieb", "gmbh",
        "kcal", "kj", "brennwert", "fett", "kohlenhydrate", "eiweiss", "salz",
        "ingredients", "nutrition", "best before", "ean", "www", "netto", "abtropfgewicht"
    ]

    private static let minimumConfidence = 0.3
}
