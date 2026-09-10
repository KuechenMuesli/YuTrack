import SwiftUI

// Die Farben der Finanzkategorien. Eine **feste, entworfene** Palette -- keine gerechnete.
//
// Vorher entstanden sie aus dem Farbkreis, aufgehaengt am Akzent des Themes. Das klang flexibel
// und war es auch, nur ergab es keine Palette, sondern zwoelf Einzelfarben: mal blass, weil ein
// Farbton bei der vorgegebenen Helligkeit kaum Buntheit traegt, mal grell, weil er viel traegt.
// Zusammen sahen sie nach nichts aus.
//
// **Die Familie kommt aus dem App-Icon.** Dessen vier Farben liegen alle im selben Band:
// Blau #3078E0 (L 0.58), Rot #E04058 (L 0.61), Orange #E88030 (L 0.70), Gruen #58B858 (L 0.70) --
// Buntheit 0.15 bis 0.20, und die Helligkeit folgt dem Farbton: warm und gelbgruen heller, blau
// und violett dunkler. Genau das laesst eine Palette natuerlich wirken, und genau daran haelt
// sich diese hier.
//
// **Dieselbe Palette in hell und dunkel.** Zwei Faessungen waeren zwei Paletten, und die Farbe
// einer Kategorie soll nicht davon abhaengen, wie das Geraet gerade eingestellt ist. Das Band
// ist deshalb so gewaehlt, dass jede Farbe auf beiden Gruenden besteht: mindestens 2.4 Kontrast
// gegen Weiss und 4.1 gegen Schwarz.
//
// Die Farbtoene sind **gemessen und optimiert**, nicht geraten: bei festgehaltenem Band wurde die
// Verteilung gesucht, die den kleinsten Abstand zwischen zwei Farben maximiert (0.087 im OKLab --
// mehr als die frei gerechnete Palette bei deutlich weniger Buntheit erreichte). Wer einen Ton
// verschiebt, sollte nachmessen.
//
// Nach zwoelf Kategorien beginnt die Palette von vorn. Das ist Absicht: eine dreizehnte Farbe,
// die noch zu den anderen passt, gibt dieses Band nicht her.
nonisolated enum FinanceCategoryColors {
    // Die Reihenfolge ist nicht die des Farbkreises, sondern springt darueber -- so liegen zwei
    // benachbarte Kategorien nie in benachbarten Farbtoenen.
    static let all: [Color] = [
        Color(red: 0.9209, green: 0.2963, blue: 0.4196),  // Rot
        Color(red: 0.0000, green: 0.7342, blue: 0.3577),  // Gruen
        Color(red: 0.6622, green: 0.2786, blue: 0.7466),  // Purpur
        Color(red: 0.7667, green: 0.6420, blue: 0.0000),  // Bernstein
        Color(red: 0.0000, green: 0.4733, blue: 0.8153),  // Blau
        Color(red: 0.9699, green: 0.3762, blue: 0.1945),  // Orangerot
        Color(red: 0.0000, green: 0.6580, blue: 0.5777),  // Petrol
        Color(red: 0.8024, green: 0.2633, blue: 0.6100),  // Pink
        Color(red: 0.5532, green: 0.7101, blue: 0.0000),  // Limette
        Color(red: 0.4335, green: 0.3440, blue: 0.8679),  // Violett
        Color(red: 0.9003, green: 0.5264, blue: 0.0000),  // Orange
        Color(red: 0.0000, green: 0.5585, blue: 0.6728)   // Azur
    ]

    static var count: Int { all.count }

    static func color(forSlot slot: Int) -> Color {
        all[((slot % all.count) + all.count) % all.count]
    }
}
