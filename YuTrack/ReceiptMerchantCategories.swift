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
            case .restaurant: ["restaurant", "gastronomie", "gastro", "essen gehen", "auswaerts", "cafe", "lieferdienst", "dining", "ausgehen", "kneipe", "imbiss"]
            case .fuel: ["tanken", "benzin", "kraftstoff", "sprit", "tankstelle", "fuel"]
            case .transport: ["transport", "mobilitaet", "auto", "bahn", "nahverkehr", "reise", "travel"]
            case .electronics: ["elektronik", "technik", "electronics", "homeoffice", "home office", "computer", "buero", "arbeitszimmer", "it"]
            case .hardware: ["baumarkt", "werkzeug", "renovierung", "hardware", "heimwerken"]
            case .furniture: ["moebel", "einrichtung", "wohnen", "furniture", "haushalt"]
            case .pharmacy: ["apotheke", "gesundheit", "medizin", "pharmacy", "health", "arzt"]
            case .fitness: ["fitness", "sport", "gym"]
            case .clothing: ["kleidung", "bekleidung", "mode", "clothing", "schuhe"]
            case .entertainment: ["freizeit", "unterhaltung", "kultur", "entertainment", "hobby", "kino", "buecher"]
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

    // "McDonald's" wird von `merchantKey` zu "mcdonald s" -- der Apostroph zaehlt als Trenner, und
    // der Eintrag "mcdonalds" traf damit nie. Fuer die Markensuche faellt er deshalb vorher weg.
    // `ReceiptParser.merchantKey` bleibt unveraendert: daran haengt der gespeicherte Schluessel
    // gelernter Haendlerregeln.
    static func brandKey(_ value: String) -> String {
        let withoutApostrophes = value.components(separatedBy: CharacterSet(charactersIn: "'\u{2019}\u{02BC}`")).joined()
        return ReceiptParser.merchantKey(withoutApostrophes)
    }

    static func match(forMerchant merchant: String) -> Match? {
        let key = brandKey(merchant)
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
        let key = brandKey(text)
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

    // Ein Bon verraet die Branche auch ohne bekannte Marke: auf der Rechnung eines Restaurants
    // stehen Tisch, Bedienung und Gedeck, auf einem Elektronikbon HDMI und SSD. Ohne diesen Schritt
    // fiel jeder Haendler, den die Markentabelle nicht kennt -- also jedes lokale Lokal --, auf die
    // erste Kategorie zurueck, und das ist die meistgenutzte: Lebensmittel.
    //
    // Gewertet wird jedes Signalwort genau einmal, damit ein oft wiederholtes Wort die Branche
    // nicht allein traegt. Uebernommen wird das Ergebnis nur bei deutlichem Vorsprung -- ein Bon,
    // der zu zwei Branchen gleich gut passt, gehoert vor das Modell, nicht in eine geratene
    // Kategorie.
    static func kind(inReceiptText text: String) -> Kind? {
        let key = brandKey(text)
        let words = Set(key.components(separatedBy: " ").filter { !$0.isEmpty })
        guard !words.isEmpty else { return nil }

        var scores: [Kind: Int] = [:]
        for signal in branchSignals {
            let hit = signal.token.contains(" ") ? key.contains(signal.token) : words.contains(signal.token)
            guard hit else { continue }
            scores[signal.kind, default: 0] += signal.weight
        }

        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= minimumBranchScore else { return nil }

        let runnerUp = ranked.count > 1 ? ranked[1].value : 0
        guard best.value >= runnerUp + requiredBranchLead else { return nil }
        return best.key
    }

    static func categoryName(inReceiptText text: String, in categoryNames: [String]) -> String? {
        guard let kind = kind(inReceiptText: text) else { return nil }
        if let match = categoryName(for: kind, in: categoryNames) { return match }
        guard let broader = kind.broader else { return nil }
        return categoryName(for: broader, in: categoryNames)
    }

    private static let minimumBranchScore = 4
    private static let requiredBranchLead = 3

    private struct BranchSignal {
        let token: String
        let kind: Kind
        let weight: Int

        init(_ token: String, _ kind: Kind, _ weight: Int = 2) {
            self.token = token
            self.kind = kind
            self.weight = weight
        }
    }

    // Gewicht 3 tragen Woerter, die praktisch nur in dieser Branche vorkommen, Gewicht 1 solche,
    // die auch anderswo auftauchen koennen. Bewusst *nicht* aufgenommen: "bar" (Zahlart auf jedem
    // Bon), "total" und "summe" (jede Rechnung), "liter" (steht auch auf jeder Milchpackung).
    private static let branchSignals: [BranchSignal] = [
        BranchSignal("tisch", .restaurant, 3),
        BranchSignal("tischnr", .restaurant, 3),
        BranchSignal("bedienung", .restaurant, 3),
        BranchSignal("kellner", .restaurant, 3),
        BranchSignal("kellnerin", .restaurant, 3),
        BranchSignal("servicekraft", .restaurant, 3),
        BranchSignal("gedeck", .restaurant, 3),
        BranchSignal("couvert", .restaurant, 3),
        BranchSignal("trinkgeld", .restaurant, 3),
        BranchSignal("bewirtung", .restaurant, 3),
        BranchSignal("gasthaus", .restaurant, 3),
        BranchSignal("gaststaette", .restaurant, 3),
        BranchSignal("wirtshaus", .restaurant, 3),
        BranchSignal("brauhaus", .restaurant, 3),
        BranchSignal("biergarten", .restaurant, 3),
        BranchSignal("ristorante", .restaurant, 3),
        BranchSignal("trattoria", .restaurant, 3),
        BranchSignal("taverna", .restaurant, 3),
        BranchSignal("speisekarte", .restaurant, 3),
        BranchSignal("vorspeise", .restaurant, 3),
        BranchSignal("hauptspeise", .restaurant, 3),
        BranchSignal("nachspeise", .restaurant, 3),
        BranchSignal("hauptgang", .restaurant, 3),
        BranchSignal("restaurant", .restaurant, 3),
        BranchSignal("pizzeria", .restaurant, 3),
        BranchSignal("bistro", .restaurant, 2),
        BranchSignal("cafe", .restaurant, 2),
        BranchSignal("gast", .restaurant, 1),
        BranchSignal("gaeste", .restaurant, 2),
        BranchSignal("menue", .restaurant, 1),

        BranchSignal("hdmi", .electronics, 3),
        BranchSignal("usb", .electronics, 3),
        BranchSignal("ssd", .electronics, 3),
        BranchSignal("festplatte", .electronics, 3),
        BranchSignal("grafikkarte", .electronics, 3),
        BranchSignal("arbeitsspeicher", .electronics, 3),
        BranchSignal("netzteil", .electronics, 3),
        BranchSignal("monitor", .electronics, 3),
        BranchSignal("tastatur", .electronics, 3),
        BranchSignal("notebook", .electronics, 3),
        BranchSignal("laptop", .electronics, 3),
        BranchSignal("drucker", .electronics, 3),
        BranchSignal("toner", .electronics, 3),
        BranchSignal("druckerpatrone", .electronics, 3),
        BranchSignal("kopfhoerer", .electronics, 3),
        BranchSignal("webcam", .electronics, 3),
        BranchSignal("router", .electronics, 3),
        BranchSignal("ladegeraet", .electronics, 2),
        BranchSignal("adapter", .electronics, 2),
        BranchSignal("kabel", .electronics, 2),
        BranchSignal("bildschirm", .electronics, 2),
        BranchSignal("garantie", .electronics, 1),

        BranchSignal("duebel", .hardware, 3),
        BranchSignal("schrauben", .hardware, 3),
        BranchSignal("bohrer", .hardware, 3),
        BranchSignal("silikon", .hardware, 3),
        BranchSignal("fliesen", .hardware, 3),
        BranchSignal("zement", .hardware, 3),
        BranchSignal("estrich", .hardware, 3),
        BranchSignal("dispersion", .hardware, 3),
        BranchSignal("schleifpapier", .hardware, 3),
        BranchSignal("winkelschleifer", .hardware, 3),
        BranchSignal("lack", .hardware, 2),
        BranchSignal("dichtmasse", .hardware, 3),
        BranchSignal("holzlatte", .hardware, 3),

        BranchSignal("pzn", .pharmacy, 3),
        BranchSignal("arzneimittel", .pharmacy, 3),
        BranchSignal("packungsbeilage", .pharmacy, 3),
        BranchSignal("zuzahlung", .pharmacy, 3),
        BranchSignal("rezept", .pharmacy, 2),
        BranchSignal("apotheke", .pharmacy, 3),

        BranchSignal("diesel", .fuel, 3),
        BranchSignal("e10", .fuel, 3),
        BranchSignal("e5", .fuel, 3),
        BranchSignal("zapfsaeule", .fuel, 3),
        BranchSignal("kraftstoff", .fuel, 3),
        BranchSignal("superbenzin", .fuel, 3),
        BranchSignal("tankstelle", .fuel, 3),

        BranchSignal("fahrschein", .transport, 3),
        BranchSignal("fahrkarte", .transport, 3),
        BranchSignal("bahncard", .transport, 3),
        BranchSignal("streckenticket", .transport, 3),
        BranchSignal("abfahrt", .transport, 2),
        BranchSignal("ankunft", .transport, 2),
        BranchSignal("reservierung", .transport, 1),

        BranchSignal("konfektionsgroesse", .clothing, 3),
        BranchSignal("umkleide", .clothing, 3),
        BranchSignal("bekleidung", .clothing, 3),
        BranchSignal("textil", .clothing, 2),
        BranchSignal("damen", .clothing, 1),
        BranchSignal("herren", .clothing, 1),

        BranchSignal("vorstellung", .entertainment, 3),
        BranchSignal("kinosaal", .entertainment, 3),
        BranchSignal("isbn", .entertainment, 3),
        BranchSignal("taschenbuch", .entertainment, 3),
        BranchSignal("leinwand", .entertainment, 2),

        BranchSignal("mitgliedsbeitrag", .fitness, 3),
        BranchSignal("trainingsvertrag", .fitness, 3),
        BranchSignal("fitnessstudio", .fitness, 3),

        BranchSignal("pfand", .groceries, 3),
        BranchSignal("leergut", .groceries, 3),
        BranchSignal("obst", .groceries, 2),
        BranchSignal("gemuese", .groceries, 2),
        BranchSignal("tiefkuehl", .groceries, 3),
        BranchSignal("molkerei", .groceries, 2),
        BranchSignal("eigenmarke", .groceries, 2),
        BranchSignal("payback", .groceries, 1),
    ]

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
