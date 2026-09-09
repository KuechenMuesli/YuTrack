import Foundation

// Sechs Ziffern. Der Code wird vorgelesen und abgetippt -- Ziffern sind dafuer die einfachste
// Form, und ein Buchstabenalphabet muesste ohnehin die Verwechsler (l/1, o/0) aussparen.
//
// **Erzeugt wird er auf dem Server**, nicht hier: bei sechs Ziffern ist ein Zusammenstoss
// moeglich, und nur der Server sieht, welche Codes gerade vergeben sind. Dass so wenige
// Moeglichkeiten genuegen, haengt an drei Dingen zusammen -- sieben Tage Gueltigkeit, die
// Moeglichkeit zurueckzuziehen, und eine Bremse gegen Raten in `accept_shopping_invite`.
nonisolated enum InviteCode {
    static let length = 6

    // Aus einem Link oder aus einer Eingabe: beide Wege muenden hier, damit ein eingetippter Code
    // mit Leerzeichen genauso trifft wie ein angetippter Link.
    //
    // Gefiltert wird auf Ziffern, und das ist bewusst grosszuegig: "483 920", "483-920" und ein
    // beliebiger Text mit genau sechs Ziffern ergeben denselben Code. Etwas Falsches kann dabei
    // nicht herauskommen -- ein Code, den es nicht gibt, wird vom Server abgewiesen, und das ist
    // eine bessere Antwort als ein Feld, das grundlos nichts tut.
    static func extract(from text: String) -> String? {
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme == "yutrack",
           url.host == "invite",
           let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
               .queryItems?.first(where: { $0.name == "code" })?.value {
            return normalize(code)
        }
        return normalize(text)
    }

    private static func normalize(_ text: String) -> String? {
        let cleaned = text.filter(\.isNumber)
        return cleaned.count == length ? cleaned : nil
    }

    // Zum Vorlesen und zum Tippen in zwei Bloecken: sechs Ziffern am Stueck verliest man sich,
    // drei und drei nicht. Die Luecke steht schon beim Eingeben, deshalb wirkt sie ab der
    // vierten Ziffer. Nur Anzeige -- eingegeben und gespeichert wird der Code ohne Luecke.
    static func spaced(_ digits: String) -> String {
        let half = length / 2
        guard digits.count > half else { return digits }
        let middle = digits.index(digits.startIndex, offsetBy: half)
        return "\(digits[digits.startIndex..<middle]) \(digits[middle...])"
    }

    // Was beim Tippen im Feld stehen bleibt: Ziffern, hoechstens so viele wie ein Code hat.
    static func digits(from text: String) -> String {
        String(text.filter(\.isNumber).prefix(length))
    }
}

// Apple liefert den Namen **nur bei der allerersten Anmeldung**. Wer sich schon einmal angemeldet
// hatte, bekommt ihn nie wieder -- dann bleibt die Mailadresse als einziger Anhaltspunkt. Besser
// ein abgeleiteter Name als "Nicht gesetzt"; aendern laesst er sich in den Einstellungen.
nonisolated enum DisplayNameSuggestion {
    static func fromEmail(_ email: String?) -> String? {
        guard let email,
              let localPart = email.split(separator: "@").first,
              !email.lowercased().hasSuffix("privaterelay.appleid.com")
        else { return nil }

        let words = localPart
            .split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" || $0 == "+" })
            .filter { !$0.allSatisfy(\.isNumber) }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }

        let name = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
