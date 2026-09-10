import Foundation

// Tags liegen als eine Zeichenkette am Datensatz, nicht als eigene Tabelle mit Beziehung. Das
// folgt `reminderLeadTimesRaw`: der Abgleich reicht solche Felder unveraendert durch, und eine
// zweite Art von Datensatz haette eine eigene Zeile, eine eigene Richtlinie und einen eigenen
// Grabstein gebraucht -- fuer eine Handvoll Woerter je Buchung.
//
// Rein und deshalb isoliert pruefbar.
// Der Tag-Filter der Buchungsliste. Er laeuft **neben** dem Praedikat, nicht darin: dessen
// groesster Zweig liegt schon bei fuenf Termen, und ab sieben bricht der Typechecker ab --
// dieselbe Entscheidung wie bei der Suche und beim Beleg-Filter.
//
// Ein Tag zaehlt **ganz**, nicht als Teiltreffer: er ist ein gewaehltes Wort, kein Suchbegriff --
// dieselbe Regel wie im `FinanceBudgetMatcher`. Wer Teiltreffer will, nimmt die Suche.
nonisolated enum FinanceTagFilter {
    // Eingeschlossene Tags wirken als **oder**, wie die Kategorien: eine Buchung genuegt, wenn sie
    // eines davon traegt. Ausschluss gewinnt immer -- sonst haette "nur Urlaub, aber ohne Spanien"
    // kein Ergebnis, das beide Angaben achtet.
    static func matches(tagsRaw: String, included: [String], excluded: [String]) -> Bool {
        guard !included.isEmpty || !excluded.isEmpty else { return true }

        let keys = Set(FinanceTagList.decode(tagsRaw).map(FinanceTagList.comparisonKey))

        if excluded.contains(where: { keys.contains(FinanceTagList.comparisonKey($0)) }) {
            return false
        }
        guard !included.isEmpty else { return true }
        return included.contains { keys.contains(FinanceTagList.comparisonKey($0)) }
    }
}

nonisolated enum FinanceTagList {
    // Ein Zeilenumbruch: er kann in einem Tag nicht vorkommen, weil `normalized` ihn entfernt.
    // Ein Komma waere naheliegender und genau deshalb falsch -- "Urlaub, Spanien" ist ein Tag.
    static let separator = "\n"
    static let maximumLength = 32

    static func decode(_ raw: String) -> [String] {
        raw.components(separatedBy: separator)
            .compactMap(normalized)
            .reduce(into: [String]()) { result, tag in
                guard !result.contains(where: { matches($0, tag) }) else { return }
                result.append(tag)
            }
    }

    static func encode(_ tags: [String]) -> String {
        tags.compactMap(normalized).joined(separator: separator)
    }

    static func normalized(_ tag: String) -> String? {
        let collapsed = tag
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(maximumLength))
    }

    // Gross- und Kleinschreibung und Akzente trennen keine Tags: wer "Urlaub" und "urlaub"
    // nebeneinander stehen haette, hat zwei Tags, die dasselbe meinen.
    static func matches(_ lhs: String, _ rhs: String) -> Bool {
        comparisonKey(lhs) == comparisonKey(rhs)
    }

    static func comparisonKey(_ tag: String) -> String {
        tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func adding(_ tag: String, to tags: [String]) -> [String] {
        guard let normalizedTag = normalized(tag) else { return tags }
        guard !tags.contains(where: { matches($0, normalizedTag) }) else { return tags }
        return tags + [normalizedTag]
    }

    static func removing(_ tag: String, from tags: [String]) -> [String] {
        tags.filter { !matches($0, tag) }
    }
}

// Welche der vorhandenen Tags oben stehen. Zwei Faelle, und sie sind verschieden:
//
//   * Steht etwas im Feld, zaehlt allein die Uebereinstimmung damit -- wer tippt, sucht.
//   * Ist das Feld leer, zaehlt die Naehe zum Buchungstitel. "Tanken" soll "Auto" vorschlagen,
//     ohne dass jemand ein "A" tippt. Fehlt das Sprachmodell, bleibt die Haeufigkeit.
nonisolated enum FinanceTagSuggestionRanker {
    struct Candidate: Equatable {
        let tag: String
        let usageCount: Int
        // Abstand zum Buchungstitel; `nil`, wenn er sich nicht bestimmen liess.
        let distance: Double?

        init(tag: String, usageCount: Int, distance: Double? = nil) {
            self.tag = tag
            self.usageCount = usageCount
            self.distance = distance
        }
    }

    static func ranked(_ candidates: [Candidate], query: String, limit: Int) -> [String] {
        let trimmed = FinanceTagList.normalized(query)
        let ordered = trimmed.map { matching(candidates, query: $0) } ?? byRelevance(candidates)
        return Array(ordered.prefix(limit))
    }

    private static func matching(_ candidates: [Candidate], query: String) -> [String] {
        let key = FinanceTagList.comparisonKey(query)

        return candidates
            .compactMap { candidate -> (Candidate, Bool)? in
                let tagKey = FinanceTagList.comparisonKey(candidate.tag)
                guard tagKey.contains(key) else { return nil }
                return (candidate, tagKey.hasPrefix(key))
            }
            // Ein Treffer am Wortanfang steht vor einem mittendrin: wer "Ur" tippt, meint
            // "Urlaub" und nicht "Naturkost".
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 }
                if lhs.0.usageCount != rhs.0.usageCount { return lhs.0.usageCount > rhs.0.usageCount }
                return lhs.0.tag.localizedCaseInsensitiveCompare(rhs.0.tag) == .orderedAscending
            }
            .map { $0.0.tag }
    }

    private static func byRelevance(_ candidates: [Candidate]) -> [String] {
        candidates
            .sorted { lhs, rhs in
                // Ohne Abstand entscheidet die Haeufigkeit -- und ein Tag mit Abstand steht immer
                // vor einem ohne, sonst verdraengt ein haeufiger, aber unpassender Tag den einen,
                // der wirklich zum Titel gehoert.
                switch (lhs.distance, rhs.distance) {
                case let (left?, right?) where left != right:
                    return left < right
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    break
                }

                if lhs.usageCount != rhs.usageCount { return lhs.usageCount > rhs.usageCount }
                return lhs.tag.localizedCaseInsensitiveCompare(rhs.tag) == .orderedAscending
            }
            .map(\.tag)
    }
}

// Wonach die Suche in den Finanzen schaut. Bewusst neben dem Praedikat und nicht darin: Titel,
// Kategorie, Notizen und Tags waeren vier Terme, und der Typechecker steigt schon bei sieben aus.
// Rein und deshalb isoliert pruefbar.
nonisolated enum FinanceTransactionSearch {
    static func matches(
        _ query: String,
        title: String,
        category: String,
        notes: String,
        tagsRaw: String
    ) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let haystack = [title, category, notes, tagsRaw].joined(separator: "\n")
        return haystack.localizedStandardContains(trimmed)
    }
}

// Wie nah ein Tag am Buchungstitel liegt. Dasselbe Sprachmodell wie beim Einordnen der
// Einkaufsartikel -- es ist ohnehin da, und wo es fehlt, bleibt die Haeufigkeit als Reihenfolge.
nonisolated enum FinanceTagSemantics {
    static func distances(from title: String, to tags: [String]) -> [String: Double] {
        let normalizedTitle = ShoppingCategoryDefaults.normalized(title)
        guard !normalizedTitle.isEmpty, !tags.isEmpty else { return [:] }
        guard let embedding = ShoppingCategoryEmbedding.best() else { return [:] }

        var result: [String: Double] = [:]
        for tag in tags {
            let normalizedTag = ShoppingCategoryDefaults.normalized(tag)
            guard !normalizedTag.isEmpty else { continue }

            let distance = embedding.distance(between: normalizedTitle, and: normalizedTag)
            // Alles jenseits davon ist kein Zusammenhang mehr, sondern Rauschen -- und wuerde
            // einen haeufig benutzten Tag ohne Abstand nach hinten schieben.
            guard distance.isFinite, distance < 1.0 else { continue }
            result[FinanceTagList.comparisonKey(tag)] = distance
        }
        return result
    }
}
