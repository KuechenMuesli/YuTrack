import Foundation

// Der einzige Ort, an dem der Dienst benannt wird. Ohne Eintrag laeuft die App wie bisher: die
// Dienste melden `notConfigured`, niemand ruft ins Leere.
nonisolated struct SupabaseConfiguration: Sendable, Equatable {
    let url: URL
    // Der oeffentliche Schluessel des Projekts (`sb_publishable_…`, bei aelteren Projekten der
    // `anon key`). Er darf im Klartext ausgeliefert werden -- was er darf, entscheiden die
    // Richtlinien in der Datenbank, nicht der Besitz des Schluessels.
    let apiKey: String

    static let resourceName = "SupabaseConfiguration"

    static func fromBundle(_ bundle: Bundle = .main) -> SupabaseConfiguration? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "plist"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return decode(data)
    }

    // Getrennt vom Laden, damit sich das Auslesen ohne Bundle pruefen laesst.
    static func decode(_ data: Data) -> SupabaseConfiguration? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let values = plist as? [String: Any],
              let rawURL = (values["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let key = (values["apiKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty, !key.isEmpty,
              let url = URL(string: rawURL)
        else { return nil }
        return SupabaseConfiguration(url: url, apiKey: key)
    }
}

// Postgres liefert Zeitstempel mal mit, mal ohne Sekundenbruchteile -- je nachdem, ob welche
// gespeichert sind. Ein Decoder, der nur eine Form kennt, scheitert deshalb an echten Daten.
nonisolated enum SupabaseDate {
    static func parse(_ text: String) -> Date? {
        withFraction.date(from: text) ?? withoutFraction.date(from: text)
    }

    static func string(from date: Date) -> String {
        withFraction.string(from: date)
    }

    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let withoutFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { container in
            let text = try container.singleValueContainer().decode(String.self)
            guard let date = parse(text) else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(codingPath: container.codingPath, debugDescription: "Zeitstempel: \(text)")
                )
            }
            return date
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(from: date))
        }
        return encoder
    }
}
