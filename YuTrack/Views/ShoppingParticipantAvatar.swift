import SwiftData
import SwiftUI

nonisolated enum ShoppingParticipantColorSlot {
    static let slotCount = FinanceCategoryPalette.slotCount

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
}

/// Ein kleiner, farbiger Kreis mit den Initialen einer Person -- CloudKit liefert kein
/// tatsaechliches Profilbild einer Apple-ID heraus, `CKUserIdentity` kennt kein Bildfeld.
/// Die Farbe kommt aus dem Ankerfarbton des aktiven Themes, der Slot ist stabil je Person
/// (`ShoppingParticipantColorSlot`), damit dieselbe Person auf jedem Geraet dieselbe Farbe hat.
struct ShoppingParticipantAvatar: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    let displayName: String
    let identityKey: String
    var diameter: CGFloat = 22

    private var theme: AppTheme {
        settings.first?.theme ?? .standard
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .overlay {
                Text(initials)
                    .font(.system(size: diameter * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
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
        guard let anchorHue = theme.primaryAccent.categoryPaletteHue else {
            return .secondary
        }
        let slot = ShoppingParticipantColorSlot.slot(for: identityKey)
        let rgb = FinanceCategoryPalette.components(forSlot: slot, anchorHue: anchorHue, lightness: 0.55)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
