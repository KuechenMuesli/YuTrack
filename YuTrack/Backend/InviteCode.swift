import Foundation

// Der Code entsteht im Geraet, nicht im Server: so bestimmt die App das Alphabet. Ohne `l`, `1`,
// `o` und `0` -- ein Code wird vorgelesen und abgetippt, und genau diese vier verwechselt man dabei.
nonisolated enum InviteCode {
    static let length = 10

    static func random() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    // Aus einem Link oder aus einer Eingabe: beide Wege muenden hier, damit ein eingetippter Code
    // mit Leerzeichen oder Grossbuchstaben genauso trifft wie ein angetippter Link.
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
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return cleaned.count == length ? cleaned : nil
    }
}
