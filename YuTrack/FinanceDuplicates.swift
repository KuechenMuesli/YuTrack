import Foundation

// Was eine Buchung ausmacht, ohne die Teile, die sich nachtraeglich aendern koennen: Tag, Betrag
// in Cent und der Titel. Die **Kategorie gehoert bewusst nicht dazu** -- sie wird beim Import von
// einem Sprachmodell bestimmt und kann bei einem zweiten Durchlauf anders ausfallen. Genau daran
// ist der Duplikatschutz des Imports vorbeigelaufen: derselbe Datensatz bekam einen anderen
// Schluessel und wurde noch einmal angelegt.
nonisolated struct FinanceDuplicateKey: Hashable, Sendable {
    let day: Int
    let cents: Int
    let title: String

    init(date: Date, amount: Double, title: String, calendar: Calendar = .current) {
        self.day = Int(calendar.startOfDay(for: date).timeIntervalSince1970)
        self.cents = Int((amount * 100).rounded())
        self.title = FinanceDuplicateKey.normalized(title)
    }

    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

nonisolated enum FinanceDuplicateFinder {
    // So viel weiss der Finder ueber eine bestehende Buchung. `weight` entscheidet, welche Kopie
    // eine Bereinigung behaelt: die mit dem meisten Inhalt.
    struct Candidate: Equatable, Sendable {
        let id: UUID
        let date: Date
        let amount: Double
        let title: String
        let hasAttachments: Bool
        let hasRecurrence: Bool
        let hasNotes: Bool

        init(
            id: UUID,
            date: Date,
            amount: Double,
            title: String,
            hasAttachments: Bool = false,
            hasRecurrence: Bool = false,
            hasNotes: Bool = false
        ) {
            self.id = id
            self.date = date
            self.amount = amount
            self.title = title
            self.hasAttachments = hasAttachments
            self.hasRecurrence = hasRecurrence
            self.hasNotes = hasNotes
        }

        var weight: Int {
            (hasAttachments ? 4 : 0) + (hasRecurrence ? 2 : 0) + (hasNotes ? 1 : 0)
        }
    }

    struct Group: Equatable, Sendable {
        let keep: Candidate
        let remove: [Candidate]

        var totalCount: Int { remove.count + 1 }
    }

    // Nur echte Mehrfachvorkommen werden gemeldet. Behalten wird die Kopie mit den meisten
    // Angaben -- ein Beleg oder eine Verknuepfung zu einer wiederkehrenden Buchung waere sonst
    // weg, obwohl daneben eine leere Kopie stehen bleibt. Bei Gleichstand entscheidet die id,
    // damit zwei Geraete dieselbe Kopie behalten.
    static func groups(in candidates: [Candidate], calendar: Calendar = .current) -> [Group] {
        var byKey: [FinanceDuplicateKey: [Candidate]] = [:]
        for candidate in candidates {
            let key = FinanceDuplicateKey(
                date: candidate.date,
                amount: candidate.amount,
                title: candidate.title,
                calendar: calendar
            )
            byKey[key, default: []].append(candidate)
        }

        return byKey
            .filter { $0.value.count > 1 }
            .map { _, group in
                let ordered = group.sorted { lhs, rhs in
                    lhs.weight == rhs.weight
                        ? lhs.id.uuidString < rhs.id.uuidString
                        : lhs.weight > rhs.weight
                }
                return Group(keep: ordered[0], remove: Array(ordered.dropFirst()))
            }
            .sorted { lhs, rhs in
                lhs.keep.date == rhs.keep.date
                    ? lhs.keep.id.uuidString < rhs.keep.id.uuidString
                    : lhs.keep.date > rhs.keep.date
            }
    }

    static func removableCount(in candidates: [Candidate], calendar: Calendar = .current) -> Int {
        groups(in: candidates, calendar: calendar).reduce(0) { $0 + $1.remove.count }
    }

    // Beim Import zaehlt die **Anzahl**, nicht nur das Vorhandensein: enthaelt eine Datei zweimal
    // "Baeckerei 3,50" am selben Tag, sind das zwei echte Einkaeufe und beide gehoeren angelegt --
    // solange nicht schon zwei davon in der App stehen. Ein Set haette den zweiten stillschweigend
    // verschluckt.
    static func importDecisions(
        existing: [FinanceDuplicateKey],
        incoming: [FinanceDuplicateKey]
    ) -> [Bool] {
        var remaining: [FinanceDuplicateKey: Int] = [:]
        for key in existing {
            remaining[key, default: 0] += 1
        }

        return incoming.map { key in
            if let count = remaining[key], count > 0 {
                remaining[key] = count - 1
                return false
            }
            return true
        }
    }
}
