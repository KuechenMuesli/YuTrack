import Foundation

// Welche eigene Kategorie zu einer Kategorie der Gruppe passt, wenn es keine gleichnamige gibt:
// "Restaurant" bei Paul soll bei Max unter "Essen gehen" landen. Drei Stufen, jede rein bis auf
// die letzte: gleicher Name, gemeinsame Woerter, dann das Modell auf dem Geraet.
//
// Keine Wortvektoren (`NLEmbedding`): fuer einzelne deutsche Kategorienamen lieferten sie
// Abstaende, die nichts mit Bedeutung zu tun hatten -- "tanken" lag naeher an "essen gehen" als
// an "auto".
nonisolated enum FinanceGroupCategoryMatcher {
    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func exactMatch(_ groupCategory: String, in ownCategories: [String]) -> String? {
        let wanted = normalized(groupCategory)
        guard !wanted.isEmpty else { return nil }
        return ownCategories.first { normalized($0) == wanted }
    }

    // Gemeinsame Woerter: "Essen" trifft "Essen gehen", "Auto & Bahn" trifft "Auto". Gezaehlt
    // wird der Anteil der Woerter der Gruppenkategorie, die in der eigenen vorkommen (und
    // umgekehrt), und nur ein klarer Sieger zaehlt.
    static func wordMatch(_ groupCategory: String, in ownCategories: [String]) -> String? {
        let wanted = Set(normalized(groupCategory).split(separator: " ").map(String.init).filter { $0.count > 2 })
        guard !wanted.isEmpty else { return nil }

        let scored = ownCategories.compactMap { own -> (String, Double)? in
            let words = Set(normalized(own).split(separator: " ").map(String.init).filter { $0.count > 2 })
            guard !words.isEmpty else { return nil }
            let shared = wanted.intersection(words).count
            guard shared > 0 else { return nil }
            return (own, Double(shared) / Double(max(wanted.count, words.count)))
        }
        .sorted { $0.1 > $1.1 }

        guard let best = scored.first else { return nil }
        if let second = scored.dropFirst().first, second.1 == best.1 { return nil }
        return best.0
    }

    // Die ganze Kette; `classify` ist das Modell auf dem Geraet und bleibt austauschbar, damit
    // sich der Rest ohne Geraet pruefen laesst.
    static func resolve(
        groupCategory: String,
        sampleTitles: [String],
        ownCategories: [String],
        classify: (String, [String]) async -> String?
    ) async -> String? {
        let candidates = ownCategories.filter { !$0.isEmpty }
        guard !candidates.isEmpty, !normalized(groupCategory).isEmpty else { return nil }

        if let exact = exactMatch(groupCategory, in: candidates) { return exact }
        if let words = wordMatch(groupCategory, in: candidates) { return words }

        let titles = sampleTitles.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(5)
        let text = titles.isEmpty
            ? "Kategorie „\(groupCategory)“"
            : "Kategorie „\(groupCategory)“, zum Beispiel: \(titles.joined(separator: ", "))"
        if let answer = await classify(text, candidates), candidates.contains(answer) {
            return answer
        }
        return nil
    }
}
