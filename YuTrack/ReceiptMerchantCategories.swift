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

    static func kind(forMerchant merchant: String) -> Kind? {
        let key = ReceiptParser.merchantKey(merchant)
        let words = Set(key.components(separatedBy: " ").filter { !$0.isEmpty })
        guard !words.isEmpty else { return nil }

        for (token, kind) in merchantTokens {
            if token.contains(" ") {
                if key.contains(token) { return kind }
            } else if words.contains(token) {
                return kind
            }
        }

        return nil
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
    private static let merchantTokens: [(String, Kind)] = [
        ("rewe", .groceries), ("edeka", .groceries), ("aldi", .groceries), ("lidl", .groceries),
        ("netto", .groceries), ("penny", .groceries), ("kaufland", .groceries), ("norma", .groceries),
        ("tegut", .groceries), ("famila", .groceries), ("marktkauf", .groceries), ("globus", .groceries),
        ("nahkauf", .groceries), ("alnatura", .groceries), ("denns", .groceries), ("bio company", .groceries),
        ("spar", .groceries), ("hofer", .groceries), ("billa", .groceries), ("migros", .groceries),
        ("coop", .groceries), ("famila", .groceries), ("combi", .groceries), ("wasgau", .groceries),
        ("frischemarkt", .groceries), ("getraenkemarkt", .groceries), ("baecker", .groceries),
        ("baeckerei", .groceries), ("metzgerei", .groceries), ("fleischerei", .groceries),

        ("dm", .drugstore), ("rossmann", .drugstore), ("budni", .drugstore), ("douglas", .drugstore),
        ("mueller", .drugstore),

        ("mcdonalds", .restaurant), ("burger king", .restaurant), ("subway", .restaurant),
        ("kfc", .restaurant), ("starbucks", .restaurant), ("vapiano", .restaurant),
        ("nordsee", .restaurant), ("five guys", .restaurant), ("dominos", .restaurant),
        ("osteria", .restaurant), ("dean david", .restaurant), ("hans im glueck", .restaurant),
        ("lieferando", .restaurant), ("wolt", .restaurant), ("uber eats", .restaurant),
        ("restaurant", .restaurant), ("pizzeria", .restaurant), ("cafe", .restaurant),
        ("kebap", .restaurant), ("kebab", .restaurant), ("imbiss", .restaurant),

        ("shell", .fuel), ("aral", .fuel), ("esso", .fuel), ("jet", .fuel), ("total", .fuel),
        ("agip", .fuel), ("orlen", .fuel), ("tankstelle", .fuel),

        ("deutsche bahn", .transport), ("db vertrieb", .transport), ("bvg", .transport),
        ("flixbus", .transport), ("uber", .transport), ("bolt", .transport), ("sixt", .transport),
        ("hertz", .transport),

        ("mediamarkt", .electronics), ("media markt", .electronics), ("saturn", .electronics),
        ("conrad", .electronics), ("cyberport", .electronics), ("notebooksbilliger", .electronics),

        ("obi", .hardware), ("bauhaus", .hardware), ("hornbach", .hardware), ("toom", .hardware),
        ("hagebau", .hardware), ("baumarkt", .hardware),

        ("ikea", .furniture), ("hoeffner", .furniture), ("poco", .furniture), ("xxxlutz", .furniture),

        ("apotheke", .pharmacy), ("apotheken", .pharmacy),

        ("mcfit", .fitness), ("fitx", .fitness), ("clever fit", .fitness), ("superfit", .fitness),
        ("urban sports", .fitness), ("fitnessstudio", .fitness), ("gold gym", .fitness),

        ("zalando", .clothing), ("primark", .clothing), ("uniqlo", .clothing), ("zara", .clothing),
        ("decathlon", .clothing), ("tk maxx", .clothing), ("snipes", .clothing), ("aboutyou", .clothing),

        ("cinemaxx", .entertainment), ("cinestar", .entertainment), ("uci kinowelt", .entertainment),
        ("thalia", .entertainment), ("hugendubel", .entertainment), ("steam games", .entertainment),
    ]
}
