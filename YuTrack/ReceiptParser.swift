import Foundation

nonisolated struct ReceiptScan: Equatable {
    let merchant: String?
    let amount: Double?

    var suggestedTitle: String? {
        guard let merchant, !merchant.isEmpty else { return nil }
        return String(localized: "Einkauf bei \(merchant)")
    }
}

nonisolated enum ReceiptParser {
    static func parse(_ text: String) -> ReceiptScan {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return ReceiptScan(
            merchant: knownFormatMerchant(in: text) ?? merchant(in: lines),
            amount: totalAmount(in: lines)
        )
    }

    // Eine Amazon-Bestelluebersicht nennt die Marke nirgends: oben steht "Bestelluebersicht",
    // darunter gleich die Anschrift. Eindeutig ist allein die Bestellnummer im Format 3-7-7 --
    // in dieser Form vergibt sie sonst niemand.
    static func knownFormatMerchant(in text: String) -> String? {
        hasAmazonOrderNumber(in: text) ? "Amazon" : nil
    }

    private static func hasAmazonOrderNumber(in text: String) -> Bool {
        for token in text.components(separatedBy: .whitespacesAndNewlines) {
            let parts = token.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 3,
                  parts[0].count == 3, parts[1].count == 7, parts[2].count == 7,
                  parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) })
            else { continue }
            return true
        }
        return false
    }

    // "Gesamtsumme" muss "Summe" schlagen, und zwar unabhaengig davon, welche Zeile weiter unten
    // steht: eine Amazon-Bestelluebersicht fuehrt beide, und dazwischen einen Gutschein. Vorher
    // lagen beide im selben Rang, es gewann der letzte Treffer -- und "gesamtsumme" traf ohnehin
    // kein Schluesselwort, weil `containsWord` ganze Woerter vergleicht.
    private static let totalKeywordTiers: [[String]] = [
        ["gesamtsumme", "gesamtbetrag", "endbetrag", "endsumme", "zu zahlen", "zahlbetrag", "gesamtpreis", "rechnungssumme"],
        ["summe", "gesamt", "total"],
        ["betrag", "brutto", "rechnungsbetrag"],
        ["ec", "girocard", "kartenzahlung", "zahlung", "visa", "mastercard", "kreditkarte", "bar"]
    ]

    private static let amountExclusions = [
        "rueckgeld", "wechselgeld", "retour", "gegeben", "mwst", "ust", "netto",
        "steuer", "trinkgeld", "rabatt", "ersparnis", "zwischensumme", "pfand",
        "gespart", "guthaben", "punkte"
    ]

    private static let legalSuffixes = [
        "gmbh & co. kg", "gmbh & co kg", "gmbh", "mbh", "ag & co. kg", " ag", " kg",
        " ohg", " se", " e.k.", " ek", " ug", "aktiengesellschaft", "& co.",
        " llc", " ltd", " inc", " b.v.", " n.v.", " s.a.", " plc"
    ]

    private static let genericTrailingWords = [
        "markt", "supermarkt", "filiale", "restaurant", "cafe", "shop", "store",
        "discount", "center", "gastronomie", "verbrauchermarkt"
    ]

    private static let addressMarkers = [
        "strasse", "str.", "platz", "allee", "weg ", "tel", "fax", "ust", "uid",
        "steuer", "www.", "http", "@", "filiale", "markt-nr", "kasse", "bon-nr",
        "datum", "uhrzeit", "vielen dank", "danke"
    ]

    static func totalAmount(in lines: [String]) -> Double? {
        for tier in totalKeywordTiers {
            var candidate: Double?

            for (index, line) in lines.enumerated() {
                let key = wordKey(line)
                guard !amountExclusions.contains(where: { containsWord($0, in: key) }) else { continue }
                guard tier.contains(where: { containsWord($0, in: key) }) else { continue }

                if let value = amounts(in: line).last {
                    candidate = value
                } else if index + 1 < lines.count, let value = amounts(in: lines[index + 1]).last {
                    candidate = value
                }
            }

            if let candidate { return candidate }
        }

        return largestAmount(in: lines)
    }

    // Eine Ueberschrift wie "Versandadresse" beendet die Suche, statt nur uebersprungen zu werden:
    // was darunter steht, ist eine Anschrift. Auf einem Kassenbon steht der Haendler ueber seiner
    // Adresse, hier geht also nichts verloren -- ohne den Abbruch wurde aus einer
    // Amazon-Bestelluebersicht erst "Versandadresse" und danach der Name des Empfaengers.
    static func merchant(in lines: [String]) -> String? {
        for line in lines.prefix(8) {
            guard !isNonMerchantHeading(line) else { return nil }
            guard line.count >= 3 else { continue }
            guard line.filter(\.isLetter).count >= 3 else { continue }
            guard !isAddressLike(line) else { continue }
            guard !containsPostalCode(line) else { continue }

            let name = cleanedMerchant(line)
            if name.filter(\.isLetter).count >= 3 { return name }
        }
        return nil
    }

    // Bewusst exakter Vergleich der ganzen Zeile: als Teilzeichenkette wuerde "Rechnung" jeden
    // Haendler treffen, der das Wort im Namen fuehrt.
    private static func isNonMerchantHeading(_ line: String) -> Bool {
        nonMerchantHeadings.contains(merchantKey(line))
    }

    private static let nonMerchantHeadings: Set<String> = [
        "versandadresse", "lieferadresse", "lieferanschrift", "rechnungsadresse",
        "rechnungsanschrift", "zahlungsart", "zahlungsweise", "bestelluebersicht",
        "bestellnummer", "bestelldatum", "rechnungsnummer", "rechnungsdatum",
        "kundennummer", "bestellbestaetigung", "lieferschein", "quittung",
        "kassenbon", "empfaenger", "deutschland", "oesterreich", "schweiz"
    ]

    // Die Summe steht auf einem Bon meist mehrfach: als Summe, als gezahlter Betrag und als
    // Bruttowert in der Steuertabelle. Die groesste Zahl ist dagegen oft ein Nebenwert.
    private static func largestAmount(in lines: [String]) -> Double? {
        let candidates = lines
            .filter { line in
                let key = wordKey(line)
                return !amountExclusions.contains(where: { containsWord($0, in: key) })
            }
            .flatMap(amounts(in:))
            .filter { $0 > 0 }

        guard !candidates.isEmpty else { return nil }

        var occurrences: [Double: Int] = [:]
        for value in candidates {
            occurrences[value, default: 0] += 1
        }

        return occurrences
            .max { lhs, rhs in
                lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key < rhs.key
            }?
            .key
    }

    private static func amounts(in line: String) -> [Double] {
        var values: [Double] = []
        let characters = Array(line)
        var index = 0

        while index < characters.count {
            guard characters[index].isNumber else {
                index += 1
                continue
            }

            let start = index
            while index < characters.count,
                  characters[index].isNumber || characters[index] == "." || characters[index] == "," {
                index += 1
            }

            // Der Mehrwertsteuersatz steht auf jedem Bon und ist die groesste Zahl darauf, sobald
            // der Einkauf unter 19 Euro liegt. Als Betrag gelesen gewinnt er jede Schaetzung.
            if isPercentage(followingIndex: index, in: characters) {
                continue
            }

            if let value = currencyValue(of: String(characters[start..<index])) {
                values.append(value)
            }
        }

        return values
    }

    private static func isPercentage(followingIndex index: Int, in characters: [Character]) -> Bool {
        var next = index
        while next < characters.count, characters[next] == " " {
            next += 1
        }
        return next < characters.count && characters[next] == "%"
    }

    private static func currencyValue(of token: String) -> Double? {
        guard let separator = token.lastIndex(where: { $0 == "," || $0 == "." }) else { return nil }

        let decimals = token[token.index(after: separator)...]
        guard decimals.count == 2, decimals.allSatisfy(\.isNumber) else { return nil }

        let integerDigits = token[..<separator].filter(\.isNumber)
        guard !integerDigits.isEmpty else { return nil }

        return Double("\(integerDigits).\(decimals)")
    }

    private static func isAddressLike(_ line: String) -> Bool {
        let key = normalized(line)
        return addressMarkers.contains { key.contains($0) }
    }

    static func merchantKey(_ value: String) -> String {
        let separated = normalized(value).map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(separated)
            .components(separatedBy: " ")
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func wordKey(_ value: String) -> String {
        " \(merchantKey(value)) "
    }

    private static func containsWord(_ keyword: String, in wordKey: String) -> Bool {
        wordKey.contains(" \(keyword) ")
    }

    private static func containsPostalCode(_ line: String) -> Bool {
        var run = 0
        for character in line {
            if character.isNumber {
                run += 1
                if run >= 5 { return true }
            } else {
                run = 0
            }
        }
        return false
    }

    private static func cleanedMerchant(_ line: String) -> String {
        var name = line.trimmingCharacters(in: CharacterSet(charactersIn: " *-–—•·.,;:#"))

        let lowercased = name.localizedLowercase
        for suffix in legalSuffixes where lowercased.contains(suffix) {
            if let range = lowercased.range(of: suffix) {
                name = String(name[..<range.lowerBound])
                break
            }
        }

        name = name
            .trimmingCharacters(in: CharacterSet(charactersIn: " *-–—•·.,;:#"))
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var words = name.components(separatedBy: " ").filter { !$0.isEmpty }

        while words.count > 1,
              let last = words.last.map({ normalized($0) }),
              genericTrailingWords.contains(last) {
            words.removeLast()
        }

        return words
            .map { word in
                word.contains(where: \.isLowercase)
                    ? word
                    : word.prefix(1) + word.dropFirst().localizedLowercase
            }
            .joined(separator: " ")
    }

    private static func normalized(_ value: String) -> String {
        value
            .localizedLowercase
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "de_DE"))
    }
}
