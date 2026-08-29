import Foundation

nonisolated enum ReceiptMerchantCategories {
    enum Kind: CaseIterable {
        case groceries
        case drugstore
        case restaurant
        case fuel
        case transport
        case electronics
        case hardware
        case furniture
        case pharmacy
        case fitness
        case clothing
        case entertainment

        var categorySynonyms: [String] {
            switch self {
            case .groceries: ["lebensmittel", "supermarkt", "einkauf", "essen", "groceries", "food", "haushalt"]
            case .drugstore: ["drogerie", "drugstore", "kosmetik", "koerperpflege", "pflege"]
            case .restaurant: ["restaurant", "gastronomie", "essen gehen", "auswaerts", "cafe", "lieferdienst", "dining"]
            case .fuel: ["tanken", "benzin", "kraftstoff", "sprit", "tankstelle", "fuel"]
            case .transport: ["transport", "mobilitaet", "auto", "bahn", "nahverkehr", "reise", "travel"]
            case .electronics: ["elektronik", "technik", "electronics"]
            case .hardware: ["baumarkt", "werkzeug", "renovierung", "hardware"]
            case .furniture: ["moebel", "einrichtung", "wohnen", "furniture"]
            case .pharmacy: ["apotheke", "gesundheit", "medizin", "pharmacy", "health"]
            case .fitness: ["fitness", "sport", "gym"]
            case .clothing: ["kleidung", "bekleidung", "mode", "clothing"]
            case .entertainment: ["freizeit", "unterhaltung", "kultur", "entertainment", "hobby"]
            }
        }

        // Wer keine eigene Tank-Kategorie fuehrt, bucht Sprit unter Transport.
        var broader: Kind? {
            self == .fuel ? .transport : nil
        }
    }

    struct Match {
        let displayName: String
        let kind: Kind
    }

    static func match(forMerchant merchant: String) -> Match? {
        let key = ReceiptParser.merchantKey(merchant)
        let words = Set(key.components(separatedBy: " ").filter { !$0.isEmpty })
        guard !words.isEmpty else { return nil }

        for entry in merchantTokens {
            let hit = entry.token.contains(" ") ? key.contains(entry.token) : words.contains(entry.token)
            if hit { return Match(displayName: entry.display, kind: entry.kind) }
        }
        return nil
    }

    // Digitale Bons tragen im Kopf oft nur die Adresse; der Markenname steht dann irgendwo im
    // Fliesstext ("REWE Markt GmbH", "Deine REWE Bonus-Vorteile"). Deshalb wird der ganze Text
    // durchsucht, aber nur ein eindeutiges Ergebnis akzeptiert - Werbung auf einem Bon nennt
    // durchaus fremde Marken.
    static func match(inReceiptText text: String) -> Match? {
        let key = ReceiptParser.merchantKey(text)
        let words = key.components(separatedBy: " ").filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }

        var counts: [String: (match: Match, count: Int)] = [:]
        for entry in merchantTokens where !entry.isReceiptTerm {
            let count = entry.token.contains(" ")
                ? occurrences(of: entry.token, in: key)
                : words.count { $0 == entry.token }
            guard count > 0 else { continue }

            let existing = counts[entry.display]?.count ?? 0
            counts[entry.display] = (Match(displayName: entry.display, kind: entry.kind), existing + count)
        }

        guard let best = counts.values.max(by: { $0.count < $1.count }) else { return nil }
        guard counts.count > 1 else { return best.match }

        // Werbung nennt fremde Marken. Nur ein deutlich haeufigerer Name ist der Haendler;
        // bei Gleichstand entscheidet das Modell.
        let ranked = counts.values.map(\.count).sorted(by: >)
        let runnerUp = ranked[1]
        return best.count >= max(2, runnerUp * 2) ? best.match : nil
    }

    private static func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, range: range) {
            count += 1
            range = found.upperBound..<haystack.endIndex
        }
        return count
    }

    static func kind(forMerchant merchant: String) -> Kind? {
        match(forMerchant: merchant)?.kind
    }

    static func categoryName(forMerchant merchant: String, in categoryNames: [String]) -> String? {
        guard let kind = kind(forMerchant: merchant) else { return nil }
        if let match = categoryName(for: kind, in: categoryNames) { return match }
        guard let broader = kind.broader else { return nil }
        return categoryName(for: broader, in: categoryNames)
    }

    static func categoryName(for kind: Kind, in categoryNames: [String]) -> String? {
        let candidates = categoryNames.map { (name: $0, key: ReceiptParser.merchantKey($0)) }

        for synonym in kind.categorySynonyms {
            if let exact = candidates.first(where: { $0.key == synonym }) {
                return exact.name
            }
        }
        for synonym in kind.categorySynonyms {
            if let partial = candidates.first(where: { $0.key.contains(synonym) }) {
                return partial.name
            }
        }
        return nil
    }

    // Mehrwortige Eintraege werden als Teilzeichenkette geprueft, einwortige nur als ganzes Wort:
    // "dm" oder "jet" wuerden sonst in beliebigen Haendlernamen mitten im Wort anschlagen.
    private struct Entry {
        let token: String
        let kind: Kind
        let display: String
        // "Netto" steht auf jedem Bon in der Steuertabelle, "Total" in mancher Summenzeile. Solche
        // Namen zaehlen nur, wenn sie als Haendlername auftreten, nicht bei der Suche im Fliesstext.
        let isReceiptTerm: Bool

        init(_ token: String, _ kind: Kind, _ display: String, isReceiptTerm: Bool = false) {
            self.token = token
            self.kind = kind
            self.display = display
            self.isReceiptTerm = isReceiptTerm
        }
    }

    private static let merchantTokens: [Entry] = [
        Entry("rewe", .groceries, "REWE"),
        Entry("edeka", .groceries, "EDEKA"),
        Entry("aldi", .groceries, "ALDI"),
        Entry("lidl", .groceries, "Lidl"),
        Entry("netto", .groceries, "Netto", isReceiptTerm: true),
        Entry("penny", .groceries, "PENNY"),
        Entry("kaufland", .groceries, "Kaufland"),
        Entry("norma", .groceries, "NORMA"),
        Entry("tegut", .groceries, "tegut"),
        Entry("famila", .groceries, "famila"),
        Entry("marktkauf", .groceries, "Marktkauf"),
        Entry("globus", .groceries, "Globus"),
        Entry("nahkauf", .groceries, "nahkauf"),
        Entry("alnatura", .groceries, "Alnatura"),
        Entry("denns", .groceries, "denn's"),
        Entry("bio company", .groceries, "Bio Company"),
        Entry("hofer", .groceries, "Hofer"),
        Entry("billa", .groceries, "BILLA"),
        Entry("migros", .groceries, "Migros"),
        Entry("combi", .groceries, "combi", isReceiptTerm: true),
        Entry("wasgau", .groceries, "Wasgau"),
        Entry("baeckerei", .groceries, "Bäckerei"),
        Entry("metzgerei", .groceries, "Metzgerei"),
        Entry("fleischerei", .groceries, "Fleischerei"),
        Entry("dm", .drugstore, "dm"),
        Entry("rossmann", .drugstore, "Rossmann"),
        Entry("budni", .drugstore, "budni"),
        Entry("douglas", .drugstore, "Douglas"),
        Entry("mcdonalds", .restaurant, "McDonald's"),
        Entry("burger king", .restaurant, "Burger King"),
        Entry("subway", .restaurant, "Subway"),
        Entry("kfc", .restaurant, "KFC"),
        Entry("starbucks", .restaurant, "Starbucks"),
        Entry("vapiano", .restaurant, "Vapiano"),
        Entry("nordsee", .restaurant, "Nordsee"),
        Entry("five guys", .restaurant, "Five Guys"),
        Entry("dominos", .restaurant, "Domino's"),
        Entry("osteria", .restaurant, "L'Osteria"),
        Entry("dean david", .restaurant, "dean&david"),
        Entry("lieferando", .restaurant, "Lieferando"),
        Entry("wolt", .restaurant, "Wolt"),
        Entry("uber eats", .restaurant, "Uber Eats"),
        Entry("pizzeria", .restaurant, "Pizzeria"),
        Entry("imbiss", .restaurant, "Imbiss"),
        Entry("shell", .fuel, "Shell"),
        Entry("aral", .fuel, "Aral"),
        Entry("esso", .fuel, "Esso"),
        Entry("jet", .fuel, "JET", isReceiptTerm: true),
        Entry("agip", .fuel, "Agip"),
        Entry("orlen", .fuel, "Orlen"),
        Entry("tankstelle", .fuel, "Tankstelle"),
        Entry("deutsche bahn", .transport, "Deutsche Bahn"),
        Entry("bvg", .transport, "BVG"),
        Entry("flixbus", .transport, "FlixBus"),
        Entry("sixt", .transport, "SIXT"),
        Entry("hertz", .transport, "Hertz"),
        Entry("mediamarkt", .electronics, "MediaMarkt"),
        Entry("media markt", .electronics, "MediaMarkt"),
        Entry("saturn", .electronics, "Saturn"),
        Entry("conrad", .electronics, "Conrad"),
        Entry("cyberport", .electronics, "Cyberport"),
        Entry("notebooksbilliger", .electronics, "notebooksbilliger"),
        Entry("obi", .hardware, "OBI"),
        Entry("bauhaus", .hardware, "BAUHAUS"),
        Entry("hornbach", .hardware, "HORNBACH"),
        Entry("toom", .hardware, "toom"),
        Entry("hagebau", .hardware, "hagebau"),
        Entry("ikea", .furniture, "IKEA"),
        Entry("hoeffner", .furniture, "Höffner"),
        Entry("poco", .furniture, "POCO"),
        Entry("xxxlutz", .furniture, "XXXLutz"),
        Entry("apotheke", .pharmacy, "Apotheke"),
        Entry("mcfit", .fitness, "McFIT"),
        Entry("fitx", .fitness, "FitX"),
        Entry("clever fit", .fitness, "clever fit"),
        Entry("superfit", .fitness, "Superfit"),
        Entry("urban sports", .fitness, "Urban Sports Club"),
        Entry("fitnessstudio", .fitness, "Fitnessstudio"),
        Entry("zalando", .clothing, "Zalando"),
        Entry("primark", .clothing, "Primark"),
        Entry("uniqlo", .clothing, "UNIQLO"),
        Entry("zara", .clothing, "ZARA"),
        Entry("decathlon", .clothing, "Decathlon"),
        Entry("tk maxx", .clothing, "TK Maxx"),
        Entry("snipes", .clothing, "SNIPES"),
        Entry("cinemaxx", .entertainment, "CinemaxX"),
        Entry("cinestar", .entertainment, "CineStar"),
        Entry("thalia", .entertainment, "Thalia"),
        Entry("hugendubel", .entertainment, "Hugendubel"),
    ]
}
