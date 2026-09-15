import Foundation

// Was aus einer Apple-Pay-Zahlung eine Buchung macht. Die Kurzbefehle-Automation "Transaktion"
// liefert Haendler, Karte und den Betrag -- letzteren als **Text** in der Schreibweise des
// Geraets ("12,34 €", "€12.34", "1.234,56 €"). Alles hier ist rein und laeuft per
// `swift WalletTransactionImport.swift` gegen Beispiele; der Intent daneben nimmt nur die
// Ergebnisse entgegen.
nonisolated enum WalletAmountParser {
    struct Parsed: Equatable {
        var amount: Double
        var isNegative: Bool
    }

    // Die letzte von Punkt oder Komma gilt als Dezimaltrenner, wenn danach hoechstens zwei
    // Ziffern stehen -- so lesen sich "1.234,56" und "1,234.56" beide richtig, und "1.234" ohne
    // Nachkommastellen bleibt eine Tausendergruppe.
    static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isNegative = trimmed.hasPrefix("-") || trimmed.hasPrefix("−") || trimmed.hasPrefix("–")
            || trimmed.contains("(") || trimmed.lowercased().contains("refund") || trimmed.lowercased().contains("erstattung")

        var digitsAndSeparators = trimmed.filter { $0.isNumber || $0 == "." || $0 == "," }
        guard digitsAndSeparators.contains(where: \.isNumber) else { return nil }

        let separators = digitsAndSeparators.indices.filter { digitsAndSeparators[$0] == "." || digitsAndSeparators[$0] == "," }
        var decimalSeparator: Character?
        if let last = separators.last {
            let fractionDigits = digitsAndSeparators.distance(from: digitsAndSeparators.index(after: last), to: digitsAndSeparators.endIndex)
            let sameSeparatorCount = separators.filter { digitsAndSeparators[$0] == digitsAndSeparators[last] }.count
            if fractionDigits > 0 && fractionDigits <= 2 && sameSeparatorCount == 1 {
                decimalSeparator = digitsAndSeparators[last]
            }
        }

        var normalized = ""
        for character in digitsAndSeparators {
            if character.isNumber {
                normalized.append(character)
            } else if character == decimalSeparator {
                normalized.append(".")
            }
        }
        digitsAndSeparators = normalized

        guard let value = Double(digitsAndSeparators), value.isFinite, value > 0 else { return nil }
        return Parsed(amount: (value * 100).rounded() / 100, isNegative: isNegative)
    }
}

// Woher die Kategorie kommt, in dieser Reihenfolge: eine gelernte Haendlerregel (dieselben
// `ReceiptMerchantRule`s wie beim Bon-Scan -- der Schluessel kommt vom Aufrufer ueber
// `ReceiptParser.merchantKey`), sonst die juengste Buchung mit demselben Haendler, sonst der
// Rueckfall. Wer die erste Wallet-Buchung einmal umkategorisiert, hat damit alle folgenden
// desselben Haendlers richtig.
nonisolated enum WalletMerchantResolver {
    struct Previous {
        var title: String
        var category: String
        var date: Date
    }

    struct Rule {
        var key: String
        var category: String
        var isConfirmed: Bool
        var updatedAt: Date
    }

    static func category(fromRules rules: [Rule], key: String, availableCategories: [String]) -> String? {
        rules
            .filter { $0.key == key && availableCategories.contains($0.category) }
            .sorted { ($0.isConfirmed ? 1 : 0, $0.updatedAt) > ($1.isConfirmed ? 1 : 0, $1.updatedAt) }
            .first?
            .category
    }

    static func normalized(_ merchant: String) -> String {
        merchant
            .lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // Erst der ganze Name, dann das erste Wort ("REWE Markt GmbH" trifft "REWE City"). Das erste
    // Wort allein nur, wenn es mindestens vier Zeichen hat -- "DB" oder "H&M" traefen sonst zu viel.
    static func category(
        forMerchant merchant: String,
        previous: [Previous],
        availableCategories: [String],
        fallback: String?
    ) -> String? {
        let key = normalized(merchant)
        guard !key.isEmpty else { return fallback }
        let usable = previous
            .filter { availableCategories.contains($0.category) }
            .sorted { $0.date > $1.date }

        if let exact = usable.first(where: { normalized($0.title) == key }) {
            return exact.category
        }

        let firstWord = key.split(separator: " ").first.map(String.init) ?? key
        if firstWord.count >= 4,
           let related = usable.first(where: { normalized($0.title).split(separator: " ").first.map(String.init) == firstWord }) {
            return related.category
        }

        return fallback
    }

    static func fallbackCategory(from categories: [String]) -> String? {
        categories.first { normalized($0) == "sonstiges" } ?? categories.first
    }

    // Die Automation kann doppelt feuern; eine gleiche Buchung binnen zwei Minuten ist dieselbe
    // Zahlung, keine zweite.
    static func isDuplicate(
        merchant: String,
        amount: Double,
        date: Date,
        previous: [(title: String, amount: Double, date: Date)],
        window: TimeInterval = 120
    ) -> Bool {
        let key = normalized(merchant)
        return previous.contains {
            normalized($0.title) == key
                && abs($0.amount - amount) < 0.005
                && abs($0.date.timeIntervalSince(date)) <= window
        }
    }
}

// Der Text, unter dem die Buchung steht: der Haendler, gesaeubert um das, was Terminals
// anhaengen ("REWE SAGT DANKE. 4711", "Lidl sagt Danke", Filialnummern).
nonisolated enum WalletMerchantTitle {
    private static let noise = ["sagt danke", "says thank you", "vielen dank", "thank you", "dankt"]

    static func clean(_ merchant: String) -> String {
        var text = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        for phrase in noise {
            if let range = text.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive]) {
                text = String(text[..<range.lowerBound])
            }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .,-/*#").union(.whitespaces))
        return text.isEmpty ? merchant.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
}

// Was die App ueber Haendler weiss, bevor der Nutzer etwas gelernt hat: Ketten und Wortteile,
// die eine Art von Geschaeft verraten, und je Art die Woerter, unter denen Nutzer so etwas in
// ihren Kategorien fuehren. Die Liste ist bewusst deutsch und bewusst grosszuegig -- eine
// Wallet-Buchung steht ohnehin "zu prüfen", ein guter Treffer spart den Griff, ein schlechter
// kostet denselben Tipp wie "Sonstiges".
nonisolated enum WalletMerchantKnowledge {
    struct Kind: Sendable {
        let id: String
        let patterns: [String]
        let categoryHints: [String]
    }

    static let kinds: [Kind] = [
        Kind(id: "gastronomie",
             patterns: ["kebab", "kebap", "döner", "doener", "pizza", "pizzeria", "restaurant", "burger", "mcdonald", "mc donald", "kfc", "subway", "sushi", "imbiss", "grill", "bistro", "trattoria", "ristorante", "osteria", "gastro", "gasthaus", "gasthof", "wirtshaus", "brauhaus", "steakhouse", "vapiano", "hans im glück", "hans im glueck", "dean&david", "dean & david", "five guys", "domino", "lieferando", "wolt", "uber eats", "curry", "thai", "asia", "wok", "falafel", "bäcker", "baecker", "backwerk", "kamps", "ditsch", "le crobag", "café", "cafe", "coffee", "starbucks", "espresso", "eisdiele", "eiscafe", "eiscafé", "bar ", "kneipe", "biergarten", "kantine", "mensa", "cafeteria", "nordsee", "block house", "peter pane", "burgerme", "l'osteria"],
             categoryHints: ["Restaurant", "Essen gehen", "Ausgehen", "Gastronomie", "Restaurants", "Essen", "Verpflegung", "Freizeit", "Lebensmittel"]),
        Kind(id: "supermarkt",
             patterns: ["netto", "lidl", "aldi", "rewe", "edeka", "penny", "kaufland", "norma", "tegut", "alnatura", "denns", "globus", "marktkauf", "famila", "combi", "nahkauf", "spar", "billa", "hofer", "biomarkt", "bio company", "supermarkt", "getraenke", "getränke", "trinkgut", "hol ab", "wochenmarkt", "metzgerei", "fleischerei", "obst", "gemüse", "gemuese"],
             categoryHints: ["Lebensmittel", "Einkauf", "Supermarkt", "Einkaufen", "Essen", "Haushalt", "Alltag"]),
        Kind(id: "drogerie",
             patterns: ["dm-drogerie", "dm drogerie", "rossmann", "mueller", "müller", "budni", "budnikowsky", "douglas", "drogerie"],
             categoryHints: ["Drogerie", "Haushalt", "Körperpflege", "Kosmetik", "Lebensmittel", "Alltag"]),
        Kind(id: "elektronik",
             patterns: ["mediamarkt", "media markt", "saturn", "apple store", "apple.com", "cyberport", "conrad", "gravis", "expert", "euronics", "notebooksbilliger", "alternate", "coolblue", "medimax"],
             categoryHints: ["Elektronik", "Technik", "Shopping", "Einkäufe", "Einkauf", "Anschaffungen", "Hobby"]),
        Kind(id: "tanken",
             patterns: ["shell", "aral", "esso", "totalenergies", "total ", "jet tankstelle", "jet ", "agip", "eni ", "orlen", "star tankstelle", "hem ", "tankstelle", "avia", "westfalen", "omv", "bft", "tankstation", "ionity", "enbw mobility", "ladesäule", "ladesaeule", "charge", "ewe go", "allego"],
             categoryHints: ["Tanken", "Auto", "Transport", "Mobilität", "Benzin", "Sprit", "Fahrzeug", "Fahrtkosten"]),
        Kind(id: "verkehr",
             patterns: ["deutsche bahn", "db vertrieb", "db fernverkehr", "db regio", "db bahn", "bahn", "hvv", "bvg", "mvg", "mvv", "vbb", "vrr", "vrs", "rmv", "kvb", "ssb", "rnv", "vgn", "vvs", "flixbus", "flixtrain", "bolt", "uber", "free now", "freenow", "tier mobility", "lime", "nextbike", "voi", "sixt", "share now", "miles mobility", "parken", "parkhaus", "parkplatz", "apcoa", "contipark", "easypark", "parkster", "lufthansa", "eurowings", "ryanair", "easyjet", "condor", "taxi"],
             categoryHints: ["Transport", "Mobilität", "Verkehr", "Reisen", "Fahrtkosten", "ÖPNV", "Bahn", "Auto", "Unterwegs"]),
        Kind(id: "kleidung",
             patterns: ["h&m", "h & m", "zara", "c&a", "c & a", "primark", "zalando", "about you", "uniqlo", "peek & cloppenburg", "peek&cloppenburg", "s.oliver", "tk maxx", "deichmann", "snipes", "foot locker", "jack wolfskin", "adidas", "nike", "esprit", "tom tailor", "new yorker", "bershka", "pull&bear", "mango", "vero moda", "jack & jones", "kik ", "takko", "ernsting", "engelhorn", "breuninger", "galeria", "karstadt", "kaufhof", "textil", "mode", "schuh"],
             categoryHints: ["Kleidung", "Mode", "Bekleidung", "Shopping", "Einkäufe", "Einkauf", "Anschaffungen"]),
        Kind(id: "gesundheit",
             patterns: ["apotheke", "pharmacy", "docmorris", "shop apotheke", "shop-apotheke", "sanitätshaus", "sanitaetshaus", "optiker", "fielmann", "apollo", "zahnarzt", "praxis", "physio"],
             categoryHints: ["Gesundheit", "Apotheke", "Medizin", "Arzt", "Körper", "Alltag"]),
        Kind(id: "wohnen",
             patterns: ["obi", "hornbach", "bauhaus", "toom", "hagebau", "hellweg", "ikea", "xxxlutz", "poco", "roller", "höffner", "hoeffner", "möbel", "moebel", "bettenlager", "jysk", "depot", "butlers", "tedi", "action", "woolworth", "nanu nana", "nanu-nana", "baumarkt", "blumen", "gärtnerei", "gaertnerei", "dehner"],
             categoryHints: ["Haushalt", "Wohnen", "Möbel", "Einrichtung", "Baumarkt", "Zuhause", "Garten", "Anschaffungen"]),
        Kind(id: "freizeit",
             patterns: ["kino", "cinemaxx", "cinestar", "uci", "theater", "museum", "zoo", "tierpark", "schwimmbad", "therme", "sauna", "fitness", "mcfit", "fitx", "clever fit", "urban sports", "john reed", "kletter", "boulder", "spotify", "netflix", "disney", "prime video", "dazn", "sky ", "steam", "playstation", "nintendo", "xbox", "itunes", "google play", "youtube", "thalia", "hugendubel", "buchhandlung", "decathlon", "sportscheck", "intersport", "eventim", "ticketmaster", "konzert", "festival", "bowling", "minigolf", "freizeitpark"],
             categoryHints: ["Freizeit", "Unterhaltung", "Hobby", "Sport", "Abos", "Abonnements", "Kultur", "Spaß", "Ausgehen"]),
        Kind(id: "fixkosten",
             patterns: ["stadtwerke", "vattenfall", "e.on", "eon ", "enbw", "rwe", "telekom", "vodafone", "o2 ", "telefónica", "telefonica", "1&1", "congstar", "rundfunk", "beitragsservice", "versicherung", "allianz", "huk", "ergo", "hausverwaltung", "vermieter"],
             categoryHints: ["Miete", "Wohnen", "Nebenkosten", "Fixkosten", "Verträge", "Versicherung", "Strom", "Internet"]),
        Kind(id: "online",
             patterns: ["amazon", "amzn", "ebay", "otto", "temu", "shein", "aliexpress", "etsy", "kaufland.de", "paypal"],
             categoryHints: ["Shopping", "Einkäufe", "Einkauf", "Online", "Anschaffungen", "Bestellungen"]),
    ]

    // Der erste Treffer zaehlt: Gastronomie steht vorn, weil "Bäckerei Müller" ein Baecker ist
    // und keine Drogerie. Verglichen wird mit einem Leerzeichen vorn und hinten, damit "dm " und "bar "
    // nur als Wort treffen und nicht mitten in "Admin" oder "Barbara".
    static func kind(forMerchant merchant: String) -> Kind? {
        let haystack = " " + WalletMerchantResolver.normalized(merchant) + " "
        return kinds.first { kind in
            kind.patterns.contains { pattern in
                let needle = WalletMerchantResolver.normalized(pattern)
                guard !needle.isEmpty else { return false }
                return pattern.hasSuffix(" ") ? haystack.contains(" " + needle + " ") : haystack.contains(needle)
            }
        }
    }
}

// Welche der **vorhandenen** Kategorien am besten zu einer Art von Geschaeft passt. Verglichen
// werden die Hinweisworte der Art mit den Kategorienamen -- erst wortgleich, dann enthalten,
// dann ueber die Aehnlichkeit, die der Aufrufer mitbringt (Wortvektoren; im Test ein Stub).
// Genommen wird die beste Kategorie ausser dem Rueckfall, auch wenn sie nur wenig passt: eine
// falsche Vermutung kostet denselben Tipp wie "Sonstiges", eine richtige spart ihn.
nonisolated enum WalletCategoryRanker {
    typealias Similarity = (_ hint: String, _ category: String) -> Double

    static func bestCategory(
        hints: [String],
        categories: [String],
        fallback: String?,
        similarity: Similarity
    ) -> String? {
        let candidates = categories.filter { $0 != fallback }
        guard !candidates.isEmpty else { return fallback }

        var best: (name: String, score: Double)?
        for category in candidates {
            // Die Hinweise stehen nach Naehe geordnet: ein enthaltener frueher Hinweis ("Essen
            // gehen" in "Essen gehen & Bars") schlaegt einen wortgleichen spaeten ("Freizeit").
            let score = hints.enumerated().map { index, hint in
                Self.score(hint: hint, category: category, similarity: similarity) - Double(index) * 0.05
            }.max() ?? 0
            if best == nil || score > best!.score {
                best = (category, score)
            }
        }
        return best?.name ?? fallback
    }

    static func score(hint: String, category: String, similarity: Similarity) -> Double {
        let normalizedHint = WalletMerchantResolver.normalized(hint)
        let normalizedCategory = WalletMerchantResolver.normalized(category)
        if normalizedHint == normalizedCategory { return 1 }
        if normalizedHint.count >= 4 && normalizedCategory.contains(normalizedHint) { return 0.9 }
        if normalizedCategory.count >= 4 && normalizedHint.contains(normalizedCategory) { return 0.85 }
        return max(0, min(0.8, similarity(hint, category)))
    }
}
