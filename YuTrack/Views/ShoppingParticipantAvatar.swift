import SwiftData
import SwiftUI

nonisolated enum ShoppingParticipantAvatarPhoto {
    // Klein gehalten, weil das Foto unveraendert in jede geteilte Liste mitgeschickt wird,
    // der die Person angehoert -- nicht einmal hochgeladen, sondern einmal je Zone.
    private static let edge: CGFloat = 160

    static func prepare(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return squared(image, edge: edge)?.jpegData(compressionQuality: 0.6)
    }

    // Mittig zugeschnitten statt nur verkleinert -- ein Hochformatfoto in einem runden Avatar
    // soll das Gesicht zeigen, nicht oben und unten Luft haben.
    private static func squared(_ image: UIImage, edge: CGFloat) -> UIImage? {
        let shortSide = min(image.size.width, image.size.height)
        let cropRect = CGRect(
            x: (image.size.width - shortSide) / 2,
            y: (image.size.height - shortSide) / 2,
            width: shortSide,
            height: shortSide
        )
        guard let cgImage = image.cgImage?.cropping(to: cropRect.applying(
            CGAffineTransform(scaleX: image.scale, y: image.scale)
        )) else { return nil }
        let cropped = UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: edge, height: edge), format: format).image { _ in
            cropped.draw(in: CGRect(x: 0, y: 0, width: edge, height: edge))
        }
    }
}

nonisolated enum ShoppingParticipantColorSlot {
    static let slotCount = FinanceCategoryPalette.slotCount

    // Die auswaehlbare Palette in den Einstellungen bleibt auf die erste Helligkeitsstufe
    // begrenzt (ein Slot je Farbton) -- zwei Stufen derselben Farbe nebeneinander in einem
    // Swatch-Picker waeren kaum zu unterscheiden.
    static let pickableSlots = Array(0..<FinanceCategoryPalette.hueCount)

    static func randomSlot() -> Int {
        pickableSlots.randomElement() ?? 0
    }

    static func slot(for userRecordName: String) -> Int {
        Int(stableHash(userRecordName) % UInt64(slotCount))
    }

    // Swifts `hashValue` ist pro Prozessstart randomisiert -- dieselbe Person haette auf zwei
    // Geraeten (oder nach einem Neustart) eine andere Farbe. Deshalb ein eigener, stabiler
    // Hash (FNV-1a), genau wie bei FinanceCategoryColorSlot.
    private static func stableHash(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    static func color(forSlot slot: Int, anchorHue: Double?) -> Color {
        guard let anchorHue else {
            // Monochromes Theme: keine Farbtoene, nur eine Helligkeitsleiter.
            let step = Double(slot % 6)
            return Color.primary.opacity(1.0 - step * 0.15)
        }
        let rgb = FinanceCategoryPalette.components(forSlot: slot, anchorHue: anchorHue, lightness: 0.55)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// Ein kleiner, farbiger Kreis mit den Initialen einer Person -- CloudKit liefert kein
/// tatsaechliches Profilbild einer Apple-ID heraus, `CKUserIdentity` kennt kein Bildfeld.
/// Die Farbe kommt aus dem Ankerfarbton des aktiven Themes, der Slot ist stabil je Person
/// (`ShoppingParticipantColorSlot`), damit dieselbe Person auf jedem Geraet dieselbe Farbe hat.
struct ShoppingParticipantAvatar: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    let displayName: String
    let identityKey: String
    // Fehlt beides, greift der stabile Hash ueber `identityKey` -- das ist der Rueckfall fuer
    // Personen, deren eigene Farbwahl noch nicht angekommen ist (z. B. direkt nach dem
    // Beitreten, oder ein nur lesender Teilnehmer, dessen Zone er nicht beschreiben darf).
    var colorSlot: Int?
    var photoData: Data?
    var diameter: CGFloat = 22

    private var theme: AppTheme {
        settings.first?.theme ?? .standard
    }

    var body: some View {
        Circle()
            .fill(photoData == nil ? color : Color.clear)
            .frame(width: diameter, height: diameter)
            .overlay {
                if let photoData, let uiImage = UIImage(data: photoData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: diameter, height: diameter)
                        .clipShape(Circle())
                } else {
                    Text(initials)
                        .font(.system(size: diameter * 0.42, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityLabel(displayName)
    }

    private var initials: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }
        let words = trimmed.split(separator: " ")
        if words.count >= 2, let first = words[0].first, let second = words[1].first {
            return String([first, second]).uppercased()
        }
        return String(trimmed.prefix(1)).uppercased()
    }

    private var color: Color {
        let slot = colorSlot ?? ShoppingParticipantColorSlot.slot(for: identityKey)
        return ShoppingParticipantColorSlot.color(forSlot: slot, anchorHue: theme.primaryAccent.categoryPaletteHue)
    }
}
