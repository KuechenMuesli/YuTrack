import Foundation

// Alles, was die Spracheingabe an einer Sprache festmacht, steht in genau einem Wert. Eine weitere
// Sprache ist eine weitere Konstante plus ein Eintrag in `supported` - kein Eingriff in Parser,
// Interpreter oder Erkennung.
nonisolated struct ShoppingVoiceLanguage: Sendable {
    let code: String
    let speechLocaleIdentifier: String
    let numberWords: [String: Double]
    let fractionWords: Set<String>
    let noiseWords: Set<String>
    let conjunctions: Set<String>
    let multiplierWords: Set<String>
    let articleWords: Set<String>
    let unitConnectorWords: Set<String>
    let unitVariants: [String: String]
    let modelInstructions: String
    let modelVocabularyIntro: String

    func instructions(vocabulary: String) -> String {
        guard !vocabulary.isEmpty else { return modelInstructions }
        return modelInstructions + "\n\n" + modelVocabularyIntro + "\n" + vocabulary
    }
}

nonisolated extension ShoppingVoiceLanguage {
    static let supported: [ShoppingVoiceLanguage] = [.german, .english]

    static let current: ShoppingVoiceLanguage = resolved(for: .current)

    static func resolved(for locale: Locale) -> ShoppingVoiceLanguage {
        guard let code = locale.language.languageCode?.identifier else { return .german }
        return supported.first { $0.code == code } ?? .german
    }
}

nonisolated extension ShoppingVoiceLanguage {
    static let german = ShoppingVoiceLanguage(
        code: "de",
        speechLocaleIdentifier: "de-DE",
        numberWords: [
            "ein": 1, "eine": 1, "einen": 1, "einem": 1, "einer": 1, "eins": 1,
            "zwei": 2, "drei": 3, "vier": 4, "fuenf": 5, "sechs": 6, "sieben": 7,
            "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwoelf": 12,
            "halbes": 0.5, "halber": 0.5, "halbe": 0.5, "anderthalb": 1.5, "dutzend": 12,
            "einmal": 1, "zweimal": 2, "dreimal": 3, "viermal": 4, "fuenfmal": 5,
            "sechsmal": 6, "siebenmal": 7, "achtmal": 8, "neunmal": 9, "zehnmal": 10
        ],
        fractionWords: ["halbes", "halbe", "halber"],
        noiseWords: ["und", "sowie", "dann", "noch", "auch", "bitte", "mal"],
        conjunctions: ["und"],
        multiplierWords: ["mal"],
        articleWords: [],
        unitConnectorWords: ["von"],
        unitVariants: [:],
        modelInstructions: """
        Du zerlegst eine diktierte deutsche Einkaufsliste in einzelne Artikel.

        Gib die Wörter unverändert und in derselben Reihenfolge zurück, nur aufgeteilt.
        Füge nichts hinzu, lass nichts weg, formuliere nichts um.

        Regeln:
        - Mehrteilige Produktnamen bleiben zusammen: "Snack Tomaten", "Griechischer Joghurt",
          "Coca Cola", "Kleine Tomaten".
        - Eine Mengenangabe gehört zu dem Artikel, den sie bezeichnet: "dreimal Bier",
          "eine Gurke", "zwei Kilo Hackfleisch".
        - Ein Zusatz mit Präposition gehört zum Artikel davor: "Snacks für Alicia".

        Beispiel:
        Eingabe: Snack Tomaten eine Gurke dreimal Bier
        Ausgabe: ["Snack Tomaten", "eine Gurke", "dreimal Bier"]
        """,
        modelVocabularyIntro: """
        Diese Artikel kauft der Nutzer regelmäßig. Erkenne sie als eigenständige Artikel und
        zerteile sie nicht:
        """
    )

    // Die kanonischen Einheiten bleiben deutsch: sie werden gespeichert und wieder geparst.
    // Fremdsprachige Varianten sind reine Erkennung und muenden in dieselben Werte.
    static let english = ShoppingVoiceLanguage(
        code: "en",
        speechLocaleIdentifier: "en-US",
        numberWords: [
            "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
            "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
            "half": 0.5, "dozen": 12,
            "once": 1, "twice": 2
        ],
        fractionWords: ["half"],
        noiseWords: ["and", "then", "also", "please", "plus"],
        conjunctions: ["and"],
        multiplierWords: ["times"],
        articleWords: ["a", "an"],
        unitConnectorWords: ["of"],
        unitVariants: [
            "piece": "Stück", "pieces": "Stück", "pcs": "Stück", "pc": "Stück",
            "pack": "Packung", "packs": "Packung", "packet": "Packung", "package": "Packung",
            "gram": "g", "grams": "g", "gramme": "g", "grammes": "g",
            "kilo": "kg", "kilos": "kg", "kilogram": "kg", "kilograms": "kg",
            "milliliter": "ml", "milliliters": "ml", "millilitre": "ml", "millilitres": "ml",
            "liter": "l", "liters": "l", "litre": "l", "litres": "l",
            "can": "Dose", "cans": "Dose", "tin": "Dose", "tins": "Dose",
            "bottle": "Flasche", "bottles": "Flasche",
            "jar": "Glas", "jars": "Glas",
            "cup": "Becher", "cups": "Becher",
            "bag": "Beutel", "bags": "Beutel",
            "bunch": "Bund", "bunches": "Bund",
            "head": "Kopf", "heads": "Kopf",
            "slice": "Scheibe", "slices": "Scheibe",
            "bar": "Riegel", "bars": "Riegel",
            "box": "Karton", "boxes": "Karton",
            "crate": "Kasten", "crates": "Kasten",
            "roll": "Rolle", "rolls": "Rolle",
            "stick": "Stange", "sticks": "Stange",
            "tray": "Schale", "trays": "Schale", "punnet": "Schale"
        ],
        modelInstructions: """
        You split a dictated English shopping list into individual items.

        Return the words unchanged and in the same order, only split up.
        Do not add anything, do not leave anything out, do not rephrase.

        Rules:
        - Multi-word product names stay together: "snack tomatoes", "greek yoghurt",
          "coca cola", "cherry tomatoes".
        - A quantity belongs to the item it describes: "three beers", "one cucumber",
          "two kilos of mince".
        - An addition with a preposition belongs to the item before it: "snacks for Alicia".

        Example:
        Input: snack tomatoes one cucumber three times beer
        Output: ["snack tomatoes", "one cucumber", "three times beer"]
        """,
        modelVocabularyIntro: """
        The user buys these items regularly. Recognise them as items in their own right and
        do not split them up:
        """
    )
}
