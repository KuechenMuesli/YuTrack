import Foundation

// Aus dem Text auf einer Verpackung den Artikelnamen zu erraten, ist Ratearbeit -- deshalb liefert
// dieser Schritt **Woerter mit einer Vorauswahl**, kein fertiges Ergebnis. Der Nutzer waehlt im
// Pruef-Dialog ab, was nicht dazugehoert; wie beim Diktat ist der Dialog Teil des Features.
nonisolated struct ShoppingPhotoTextLine: Equatable, Sendable {
    let text: String
    // Bounding-Box relativ zum Bild (0...1), so wie Vision sie liefert.
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let confidence: Double

    init(text: String, x: Double = 0, y: Double = 0, width: Double, height: Double, confidence: Double = 1) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.confidence = confidence
    }

    // Die kuerzere Kante ist die Schrifthoehe -- und zwar unabhaengig davon, ob die Zeile waagerecht
    // oder gedreht steht. Die Hoehe allein taeuscht: "SORTE DES JAHRES" laeuft senkrecht am Rand
    // einer Packung und ist damit hoch, aber winzig gesetzt.
    var fontSize: Double { min(width, height) }

    var isLandscape: Bool { width >= height }
}

nonisolated struct ShoppingPhotoWord: Equatable, Identifiable, Sendable {
    let id: Int
    let text: String
    // Was die Erkennung fuer Teil des Namens haelt. Der Nutzer kann jedes Wort umschalten.
    let isSuggested: Bool
}

nonisolated enum ShoppingPhotoLabelReader {
    static func words(from lines: [ShoppingPhotoTextLine], limit: Int = 14) -> [ShoppingPhotoWord] {
        let usable = lines.filter(isUsable)
        guard let largest = usable.map(\.fontSize).max(), largest > 0 else { return [] }

        // Steht die Mehrheit der Zeilen quer, ist das ganze Etikett gedreht -- dann laeuft die
        // Lesereihenfolge von rechts nach links statt von oben nach unten.
        let rotated = usable.count { $0.isLandscape } * 2 < usable.count
        let ordered = usable.sorted { lhs, rhs in
            let primary = rotated ? (lhs.x, rhs.x) : (lhs.y, rhs.y)
            // Zwei Zeilen nebeneinander stehen in der Leserichtung gleich weit vorn; dann
            // entscheidet die andere Achse. Ohne das rutschte auf einem gedrehten Etikett die
            // Marke mitten in den Namen.
            guard abs(primary.0 - primary.1) > sameLineTolerance else {
                return rotated ? lhs.y > rhs.y : lhs.x < rhs.x
            }
            return primary.0 > primary.1
        }

        var collected: [(text: String, isSuggested: Bool)] = []
        var seen = Set<String>()

        for line in ordered {
            // Ein Wort gehoert zum Namen, wenn seine Zeile in der Groessenordnung der groessten
            // steht. Der Rest bleibt waehlbar, nur eben nicht vorausgewaehlt.
            let isProminent = line.fontSize >= largest * prominenceShare
            for token in tokens(in: line.text) {
                guard seen.insert(token.lowercased()).inserted else { continue }
                collected.append((token, isProminent && !isDecoration(token)))
                if collected.count >= limit { break }
            }
            if collected.count >= limit { break }
        }

        return merginHyphenatedWords(collected)
            .enumerated()
            .map { ShoppingPhotoWord(id: $0.offset, text: $0.element.text, isSuggested: $0.element.isSuggested) }
    }

    // "WEIZEN-" und "VOLLKORN" stehen auf der Packung untereinander, gemeint ist ein Wort. Ein
    // Trennstrich am Zeilenende sagt das ausdruecklich -- ihn stehen zu lassen ergaebe
    // "Weizen- Vollkorn".
    private static func merginHyphenatedWords(
        _ words: [(text: String, isSuggested: Bool)]
    ) -> [(text: String, isSuggested: Bool)] {
        var merged: [(text: String, isSuggested: Bool)] = []
        var index = 0

        while index < words.count {
            let current = words[index]
            if current.text.hasSuffix("-"), index + 1 < words.count {
                let next = words[index + 1]
                merged.append((current.text + next.text, current.isSuggested || next.isSuggested))
                index += 2
                continue
            }
            merged.append(current)
            index += 1
        }

        return merged
    }

    static func joined(_ words: [ShoppingPhotoWord], selected: Set<Int>) -> String {
        words
            .filter { selected.contains($0.id) }
            .map(\.text)
            .joined(separator: " ")
    }

    static func defaultSelection(_ words: [ShoppingPhotoWord]) -> Set<Int> {
        Set(words.filter(\.isSuggested).map(\.id))
    }

    private static func tokens(in text: String) -> [String] {
        text
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?*•\"'()")) }
            .filter { token in
                token.count >= 2
                    && token.filter(\.isLetter).count >= 2
                    && isLatin(token)
                    && !isNoiseToken(token)
            }
            .map(titleCasedIfShouting)
    }

    private static func isUsable(_ line: ShoppingPhotoTextLine) -> Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.filter(\.isLetter).count >= 2 else { return false }
        guard line.confidence >= minimumConfidence else { return false }
        return !isNoiseLine(trimmed)
    }

    // Ganze Zeilen, die auf jeder Verpackung stehen und nie zum Namen gehoeren.
    private static func isNoiseLine(_ text: String) -> Bool {
        let key = normalized(text)
        if noiseLineWords.contains(where: { key.contains($0) }) { return true }
        // Zutatenlisten und Naehrwerttabellen sind lang und voller Kommata.
        if text.count > 28, text.filter({ $0 == "," }).count >= 2 { return true }
        let digits = text.filter(\.isNumber).count
        return digits > text.count / 2
    }

    // Einzelne Woerter, die neben dem Namen stehen duerfen, ihn aber nie ausmachen.
    private static func isNoiseToken(_ token: String) -> Bool {
        let key = normalized(token)
        if key.range(of: "^[0-9.,x]+(g|kg|ml|l|cl|st|stk)?$", options: .regularExpression) != nil { return true }
        return noiseTokens.contains(key)
    }

    // Werbung steht oft genauso gross wie der Name. Sie bleibt waehlbar -- vorausgewaehlt ist sie
    // nicht, denn "extra fit" oder "knusprig" gehoert in keinen Einkaufszettel.
    private static func isDecoration(_ token: String) -> Bool {
        decorationWords.contains(normalized(token))
    }

    // Produktnamen stehen auf der Packung oft ganz in Grossbuchstaben. Auf einem Einkaufszettel
    // wirkt "HÄHNCHENBRUST" wie Geschrei, also zurueck in die uebliche Schreibweise -- und zwar
    // nur, wenn das ganze Wort gross steht: "ja!", "Finesse" oder "XXL" bleiben, wie sie sind.
    private static func titleCasedIfShouting(_ token: String) -> String {
        let letters = token.filter(\.isLetter)
        guard letters.count >= 2, letters.allSatisfy(\.isUppercase) else { return token }

        // Jeder Teil eines zusammengesetzten Wortes faengt neu an: "WEIZEN-VOLLKORN" wird zu
        // "Weizen-Vollkorn", nicht zu "Weizen-vollkorn".
        var result = ""
        var startsWord = true
        for character in token {
            if character.isLetter {
                result.append(startsWord ? character : Character(character.lowercased()))
                startsWord = false
            } else {
                result.append(character)
                startsWord = true
            }
        }
        return result
    }

    // Die Erkennung greift bei verzierten Schriften gelegentlich ins kyrillische oder griechische
    // Alphabet. Solche Bruchstuecke sind nie ein Artikelname.
    private static func isLatin(_ token: String) -> Bool {
        token
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .filter(\.isLetter)
            .allSatisfy { $0.isASCII }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    private static let noiseLineWords = [
        "zutaten", "naehrwert", "nahrwert", "durchschnittlich", "mindestens haltbar",
        "haltbar bis", "kuhl", "aufbewahren", "hergestellt", "vertrieb",
        "kcal", "brennwert", "kohlenhydrate", "eiweiss", "serviervorschlag",
        "ingredients", "nutrition", "best before", "nutri-score", "www", "abtropfgewicht",
        "verfeinert", "gepokelt", "gegart", "sorte des jahres"
    ]

    private static let noiseTokens: Set<String> = [
        "gmbh", "kg", "co", "ean", "de", "eg", "eu", "nr", "mit", "und", "aus", "der", "die", "das",
        "taste", "neu", "new"
    ]

    private static let decorationWords: Set<String> = [
        "natuerlich", "naturlich", "frischer", "frisch", "geschmack",
        "knusprig", "lecker", "delikat", "weniger", "zucker", "original", "originalen",
        "wurzung", "premium", "classic", "feine", "fein", "beste", "bester", "qualitat"
    ]

    private static let minimumConfidence = 0.3
    // An echten Fotos ermittelt: der Zusatz eines Produktnamens ("Butter Chicken",
    // "Haehnchenbrust") steht bei 30 bis 36 Prozent der groessten Schrift. Darunter faengt das
    // Kleingedruckte an.
    private static let prominenceShare = 0.28
    private static let sameLineTolerance = 0.02
}
