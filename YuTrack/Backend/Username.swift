import Foundation

// Dieselbe Regel wie die Bedingung in der Datenbank -- die eine prueft, die andere sagt es dem
// Nutzer, bevor er auf Sichern tippt. Weichen beide voneinander ab, kommt der Fehler erst vom
// Server und ohne brauchbaren Hinweis.
nonisolated enum Username {
    static let minimumLength = 3
    static let maximumLength = 20

    static func isValid(_ candidate: String) -> Bool {
        let value = candidate
        guard value.count >= minimumLength, value.count <= maximumLength else { return false }
        guard !value.contains("..") else { return false }
        guard let first = value.first, let last = value.last,
              isAlphanumeric(first), isAlphanumeric(last) else { return false }
        return value.allSatisfy { isAlphanumeric($0) || $0 == "_" || $0 == "." }
    }

    // Was der Nutzer tippt, wird zurechtgebogen statt abgelehnt: Grossbuchstaben klein, Leerzeichen
    // und Umlaute zu etwas Erlaubtem. Erst wenn danach nichts Brauchbares uebrig ist, gilt die
    // Eingabe als ungueltig.
    static func normalize(_ candidate: String) -> String {
        let folded = candidate
            .lowercased()
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")

        var result = ""
        for character in folded {
            if isAlphanumeric(character) || character == "_" || character == "." {
                result.append(character)
            } else if character == " " || character == "-" {
                result.append("_")
            }
        }

        while result.contains("..") {
            result = result.replacingOccurrences(of: "..", with: ".")
        }
        while let first = result.first, !isAlphanumeric(first) {
            result.removeFirst()
        }
        while let last = result.last, !isAlphanumeric(last) {
            result.removeLast()
        }

        return String(result.prefix(maximumLength))
    }

    // Nach der Anmeldung mit Apple wird **nicht** nach einem Namen gefragt -- Apple sieht das als
    // ueberfluessigen Schritt nach einer Anmeldung, die Namen und Mail schon liefert. Also wird
    // einer abgeleitet, und der Nutzer kann ihn spaeter aendern.
    static func suggestion(fromEmail email: String?, randomSuffix: () -> String = { randomToken() }) -> String {
        guard let email, let localPart = email.split(separator: "@").first else {
            return "user_" + randomSuffix()
        }

        // Wer "E-Mail verbergen" waehlt, bekommt eine Weiterleitungsadresse, deren oertlicher
        // Teil eine zufaellige Zeichenfolge ist. Daraus einen Namen zu bauen ergaebe Kauderwelsch,
        // das aussieht, als haette man es sich ausgedacht.
        if email.lowercased().hasSuffix("privaterelay.appleid.com") {
            return "user_" + randomSuffix()
        }

        let normalized = normalize(String(localPart))
        guard normalized.count >= minimumLength else {
            return "user_" + randomSuffix()
        }
        return normalized
    }

    // Ist der Wunschname vergeben, haengt eine Zahl dran -- abgeschnitten wird vorne, damit der
    // Name die Laengengrenze nicht reisst.
    static func nextCandidate(after taken: String, attempt: Int, randomSuffix: () -> String = { randomToken(length: 4) }) -> String {
        let suffix = attempt <= 3 ? String(attempt + 1) : randomSuffix()
        let room = maximumLength - suffix.count
        var base = String(taken.prefix(room))
        while let last = base.last, !isAlphanumeric(last) {
            base.removeLast()
        }
        return base.isEmpty ? "user_" + suffix : base + suffix
    }

    static func randomToken(length: Int = 6) -> String {
        let alphabet = Array("abcdefghijkmnopqrstuvwxyz23456789")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    // Klein geschrieben ist Teil der Regel, nicht bloss eine Empfehlung: die Datenbank kennt nur
    // Kleinbuchstaben, damit "Paul" und "paul" nicht zwei Personen sind.
    private static func isAlphanumeric(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return character.isNumber || (character.isLetter && character.isLowercase)
    }
}
