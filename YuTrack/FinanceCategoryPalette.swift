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

    // **Die Helligkeit haengt am Farbton, nicht an einer Konstante.** Das ist der ganze
    // Unterschied zwischen einer bunten und einer braunen Palette: Gelb bei L = 0.68 ist Oliv,
    // und Gelbgruen daneben ist Khaki -- bei zwoelf Farbtoenen bestand damit ein Viertel der
    // Palette aus Braun. Gelb braucht ~0.85, Blau ~0.58, damit beide als *ihre* Farbe gelesen
    // werden.
    //
    // Der Verlauf dazwischen ist ein Kosinus um den Gelbwinkel: er ist stetig, hat keine Kanten,
    // und er gilt fuer jeden Anker -- die Palette dreht sich mit dem Theme, ohne dass jemand
    // zwoelf Werte von Hand nachziehen muss.
    private static let yellowHue = 1.92
    private static let baseLightness = 0.70
    // 0.17 ist gemessen, nicht geschaetzt: darunter und darueber ruecken Orange und Gelb wieder
    // zusammen -- sie liegen mit 30 Grad Abstand ohnehin am dichtesten beieinander.
    private static let lightnessSwing = 0.17

    static func lightness(forHue hue: Double, base: Double) -> Double {
        base + lightnessSwing * cos(hue - yellowHue)
    }

    // Der zweite Durchgang liegt zwischen den Farbtoenen des ersten und etwas *heller*. Dunkler
    // hiess bei warmen Farbtoenen zwangslaeufig braun oder oliv -- damit bestand die halbe Palette
    // daraus. Der halbe Farbtonschritt haelt die beiden Durchgaenge trotz gleicher Richtung
    // auseinander.
    private static let secondaryLightnessFactor = 1.10
    private static let secondaryHueOffsetSteps = 0.5

    static func components(
        forSlot slot: Int,
        anchorHue: Double,
        lightness: Double
    ) -> (red: Double, green: Double, blue: Double) {
        let wrapped = ((slot % slotCount) + slotCount) % slotCount
        let hueIndex = ((wrapped % hueCount) * hueStride) % hueCount
        let step = Double(wrapped / hueCount)
        let hue = anchorHue
            + 2 * .pi * Double(hueIndex) / Double(hueCount)
            + 2 * .pi * secondaryHueOffsetSteps * step / Double(hueCount)
        let tuned = self.lightness(forHue: hue, base: lightness) * pow(secondaryLightnessFactor, step)

        return displayable(lightness: min(max(tuned, 0.35), 0.92), chroma: chroma, hue: hue)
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
