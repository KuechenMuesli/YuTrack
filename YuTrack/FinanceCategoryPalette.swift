import Foundation

nonisolated enum FinanceCategoryPalette {
    static let hueCount = 12
    static let lightnessStepCount = 2
    static let slotCount = hueCount * lightnessStepCount

    // Teilerfremd zu hueCount: aufeinanderfolgende Kategorien springen dadurch weit ueber den
    // Farbkreis, statt als benachbarte Farbtoene nebeneinander zu liegen.
    private static let hueStride = 5

    // Kraeftiger als zuvor (0.24). Was davon wirklich darstellbar ist, grenzt `displayable` je
    // Farbton ohnehin ein -- der Wert ist eine Obergrenze, kein Versprechen.
    private static let chroma = 0.34

    // **Die Helligkeit gibt der Farbton vor, nicht eine Konstante -- und zwar die, bei der er am
    // meisten Buntheit traegt.**
    //
    // Der Farbraum laesst je Farbton nur bis zu einer bestimmten Buntheit zu, und dieses Maximum
    // haengt stark an der Helligkeit: Gelb kann bei L = 0.85 sehr bunt sein und ist bei 0.68
    // Oliv, Blau ist umgekehrt bei 0.55 kraeftig und bei 0.80 ausgewaschen. Wer eine feste
    // Helligkeit vorgibt, bekommt deshalb zwangslaeufig eine Palette, in der die Haelfte der
    // Farben blass ist -- und zwar immer dieselbe Haelfte.
    //
    // Gesucht wird daher je Farbton der **Scheitel**: die Helligkeit mit der groessten
    // darstellbaren Buntheit. Das ist der Punkt, an dem eine Farbe am meisten nach sich selbst
    // aussieht. Die Grundhelligkeit des Aufrufers verschiebt ihn nur noch leicht -- im
    // Dunkelmodus etwas heller.
    private static let referenceLightness = 0.70

    // Nach oben begrenzt, obwohl der Scheitel dort mehr Buntheit haette: Gelbgruen und Tuerkis
    // liegen sonst bei L = 0.9, und was auf weissem Grund kaum noch zu sehen ist, nuetzt als
    // Kategoriefarbe nichts -- egal wie bunt es ist. Nach unten dasselbe fuer Dunkelblau.
    private static let minimumLightness = 0.50
    private static let maximumLightness = 0.84

    // **Gestaucht, nicht abgeschnitten.** Ein harter Deckel drueckte alles Helle auf denselben
    // Wert -- Cyan und Tuerkis lagen danach beide bei 0.82 und liessen sich nicht mehr
    // auseinanderhalten. Der Scheitelbereich wird deshalb in den erlaubten Bereich abgebildet:
    // die Reihenfolge und die Abstaende bleiben, nur enger.
    static func lightness(forHue hue: Double, base: Double) -> Double {
        let span = max(cuspRange.upper - cuspRange.lower, 0.0001)
        let normalized = (cuspLightness(forHue: hue) - cuspRange.lower) / span
        let mapped = minimumLightness + normalized * (maximumLightness - minimumLightness)
        return min(max(mapped + base - referenceLightness, 0.40), 0.88)
    }

    private static let cuspRange: (lower: Double, upper: Double) = (
        cuspTable.min() ?? 0.45,
        cuspTable.max() ?? 0.90
    )

    // Die Scheitelsuche kostet ein paar hundert Farbraumproben. Sie haengt allein am Farbton, und
    // der Verlauf ueber den Farbkreis ist glatt -- eine Tabelle mit 64 Stuetzstellen und linearer
    // Interpolation trifft ihn auf Tausendstel genau. `static let` wird einmal und nebenlaeufig
    // sicher aufgebaut; ohne sie liefe die Suche bei jedem Zeichnen erneut.
    private static let cuspTableSize = 64
    private static let cuspTable: [Double] = (0..<cuspTableSize).map {
        exactCuspLightness(forHue: 2 * .pi * Double($0) / Double(cuspTableSize))
    }

    static func cuspLightness(forHue hue: Double) -> Double {
        let turns = hue / (2 * .pi)
        let position = (turns - turns.rounded(.down)) * Double(cuspTableSize)
        let lower = Int(position) % cuspTableSize
        let upper = (lower + 1) % cuspTableSize
        let fraction = position - Double(Int(position))
        return cuspTable[lower] + (cuspTable[upper] - cuspTable[lower]) * fraction
    }

    // Die Kurve "hoechste Buntheit ueber Helligkeit" hat je Farbton genau einen Scheitel, deshalb
    // genuegt eine Dreiteilungssuche.
    static func exactCuspLightness(forHue hue: Double) -> Double {
        var low = 0.30
        var high = 0.95
        for _ in 0..<14 {
            let third = (high - low) / 3
            let a = low + third
            let b = high - third
            if maximumChroma(lightness: a, hue: hue) < maximumChroma(lightness: b, hue: hue) {
                low = a
            } else {
                high = b
            }
        }
        return (low + high) / 2
    }

    static func maximumChroma(lightness: Double, hue: Double) -> Double {
        var low = 0.0
        var high = 0.5
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if isInGamut(linearRGB(lightness: lightness, chroma: mid, hue: hue)) {
                low = mid
            } else {
                high = mid
            }
        }
        return low
    }

    // Der zweite Durchgang liegt zwischen den Farbtoenen des ersten und etwas *heller*. Dunkler
    // hiess bei warmen Farbtoenen zwangslaeufig braun oder oliv -- damit bestand die halbe Palette
    // daraus. Der halbe Farbtonschritt haelt die beiden Durchgaenge trotz gleicher Richtung
    // auseinander.
    private static let secondaryLightnessFactor = 1.10
    private static let secondaryHueOffsetSteps = 0.5

    // `chromaScale` ist der Regler fuer den Dunkelmodus -- **nicht** die Helligkeit.
    //
    // Eine Anhebung der Helligkeit schiebt einen Farbton vom Scheitel weg, und dort traegt er
    // weniger Buntheit: genau so wurde Orange auf dunklem Grund wieder blass. Auf Schwarz wirken
    // volle Farben ausserdem greller als auf Weiss -- was hier fehlt, ist Buntheit, nicht
    // Helligkeit. Die Helligkeit bleibt deshalb in beiden Erscheinungsbildern am Scheitel.
    static func components(
        forSlot slot: Int,
        anchorHue: Double,
        lightness: Double,
        chromaScale: Double = 1
    ) -> (red: Double, green: Double, blue: Double) {
        let wrapped = ((slot % slotCount) + slotCount) % slotCount
        let hueIndex = ((wrapped % hueCount) * hueStride) % hueCount
        let step = Double(wrapped / hueCount)
        let hue = anchorHue
            + 2 * .pi * Double(hueIndex) / Double(hueCount)
            + 2 * .pi * secondaryHueOffsetSteps * step / Double(hueCount)
        let tuned = self.lightness(forHue: hue, base: lightness) * pow(secondaryLightnessFactor, step)

        return displayable(
            lightness: min(max(tuned, 0.35), 0.92),
            chroma: chroma * chromaScale,
            hue: hue
        )
    }

    static func hue(ofRed red: Double, green: Double, blue: Double) -> Double? {
        let lab = oklab(red: red, green: green, blue: blue)
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        guard chroma > 0.02 else { return nil }
        return atan2(lab.b, lab.a)
    }

    // Nicht jeder Farbton traegt bei gleicher Helligkeit gleich viel Buntheit. Das Chroma wird
    // deshalb auf den je Farbton darstellbaren Wert eingegrenzt - ohne das kippen einzelne
    // Farben beim Abschneiden in einen anderen Farbton.
    private static func displayable(
        lightness: Double,
        chroma: Double,
        hue: Double
    ) -> (red: Double, green: Double, blue: Double) {
        var low = 0.0
        var high = chroma

        for _ in 0..<16 {
            let mid = (low + high) / 2
            if isInGamut(linearRGB(lightness: lightness, chroma: mid, hue: hue)) {
                low = mid
            } else {
                high = mid
            }
        }

        let rgb = linearRGB(lightness: lightness, chroma: low, hue: hue)
        return (
            red: encodeGamma(rgb.red),
            green: encodeGamma(rgb.green),
            blue: encodeGamma(rgb.blue)
        )
    }

    private static func linearRGB(
        lightness: Double,
        chroma: Double,
        hue: Double
    ) -> (red: Double, green: Double, blue: Double) {
        let a = chroma * cos(hue)
        let b = chroma * sin(hue)

        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)

        return (
            red: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            green: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            blue: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    private static func oklab(red: Double, green: Double, blue: Double) -> (L: Double, a: Double, b: Double) {
        let r = decodeGamma(red)
        let g = decodeGamma(green)
        let bl = decodeGamma(blue)

        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)

        return (
            L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func isInGamut(_ rgb: (red: Double, green: Double, blue: Double)) -> Bool {
        let tolerance = 0.0001
        return [rgb.red, rgb.green, rgb.blue].allSatisfy { $0 >= -tolerance && $0 <= 1 + tolerance }
    }

    private static func encodeGamma(_ value: Double) -> Double {
        let clamped = max(0, min(1, value))
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
    }

    private static func decodeGamma(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
