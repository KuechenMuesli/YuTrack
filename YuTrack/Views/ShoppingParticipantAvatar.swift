import SwiftData
import SwiftUI

nonisolated enum ShoppingParticipantAvatarPhoto {
    // Klein gehalten, weil das Foto unveraendert in jede geteilte Liste mitgeschickt wird,
    // der die Person angehoert -- nicht einmal hochgeladen, sondern einmal je Zone. Dieselbe
    // Kantenlaenge nimmt auch der interaktive Ausschnitt (`ShoppingParticipantPhotoCropView`),
    // damit nicht zwei verschiedene Aufloesungen fuer denselben Zweck entstehen.
    static let edge: CGFloat = 160
}

/// Zoomen und Verschieben, bevor ein Foto als Profilbild landet -- ohne das entscheidet der
/// automatische Mittenzuschnitt, was zu sehen ist, und trifft bei einem nicht mittig
/// stehenden Gesicht daneben.
struct ShoppingParticipantPhotoCropView: View {
    let image: UIImage
    let onDone: (Data) -> Void
    let onCancel: () -> Void

    @State private var userScale: CGFloat = 1
    @State private var steadyUserScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var steadyOffset: CGSize = .zero

    private let outputEdge = ShoppingParticipantAvatarPhoto.edge
    private let minUserScale: CGFloat = 1
    private let maxUserScale: CGFloat = 4

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let frameSide = min(proxy.size.width, proxy.size.height) - 32
                let baseScale = max(frameSide / image.size.width, frameSide / image.size.height)
                let totalScale = baseScale * userScale

                ZStack {
                    Color.black.ignoresSafeArea()

                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: image.size.width * totalScale, height: image.size.height * totalScale)
                        .offset(clampedOffset(offset, frameSide: frameSide, totalScale: totalScale))
                        .frame(width: frameSide, height: frameSide)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .contentShape(Circle())
                        .gesture(
                            SimultaneousGesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        userScale = (steadyUserScale * value).clamped(to: minUserScale...maxUserScale)
                                    }
                                    .onEnded { _ in
                                        steadyUserScale = userScale
                                    },
                                DragGesture()
                                    .onChanged { value in
                                        let proposed = CGSize(
                                            width: steadyOffset.width + value.translation.width,
                                            height: steadyOffset.height + value.translation.height
                                        )
                                        offset = clampedOffset(proposed, frameSide: frameSide, totalScale: totalScale)
                                    }
                                    .onEnded { _ in
                                        steadyOffset = offset
                                    }
                            )
                        )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .onChange(of: frameSide) { _, _ in
                    offset = clampedOffset(offset, frameSide: frameSide, totalScale: totalScale)
                    steadyOffset = offset
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") {
                            let cropped = render(frameSide: frameSide, baseScale: baseScale)
                            if let data = cropped.jpegData(compressionQuality: 0.6) {
                                onDone(data)
                            } else {
                                onCancel()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Ausschnitt wählen")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // Das Bild darf sich nie so weit verschieben lassen, dass der Kreis eine Luecke zeigt --
    // die verschobene Kante muss immer mindestens an der Kreis-Kante ankommen.
    private func clampedOffset(_ proposed: CGSize, frameSide: CGFloat, totalScale: CGFloat) -> CGSize {
        let displayedWidth = image.size.width * totalScale
        let displayedHeight = image.size.height * totalScale
        let maxX = max(0, (displayedWidth - frameSide) / 2)
        let maxY = max(0, (displayedHeight - frameSide) / 2)
        return CGSize(
            width: proposed.width.clamped(to: -maxX...maxX),
            height: proposed.height.clamped(to: -maxY...maxY)
        )
    }

    // Zeichnet exakt das, was innerhalb des Kreises zu sehen war, direkt in ein
    // quadratisches Ausgabebild -- dieselbe Transformation (Skalierung + Verschiebung), nur
    // von der Bildschirm- in die Ausgabegroesse umgerechnet.
    private func render(frameSide: CGFloat, baseScale: CGFloat) -> UIImage {
        let displayScale = outputEdge / frameSide
        let totalScale = baseScale * userScale * displayScale

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: outputEdge, height: outputEdge), format: format).image { _ in
            let drawWidth = image.size.width * totalScale
            let drawHeight = image.size.height * totalScale
            let drawX = outputEdge / 2 - drawWidth / 2 + offset.width * displayScale
            let drawY = outputEdge / 2 - drawHeight / 2 + offset.height * displayScale
            image.draw(in: CGRect(x: drawX, y: drawY, width: drawWidth, height: drawHeight))
        }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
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
    @Environment(\.appTheme) private var theme: AppTheme

    let displayName: String
    let identityKey: String
    // Fehlt beides, greift der stabile Hash ueber `identityKey` -- das ist der Rueckfall fuer
    // Personen, deren eigene Farbwahl noch nicht angekommen ist (z. B. direkt nach dem
    // Beitreten, oder ein nur lesender Teilnehmer, dessen Zone er nicht beschreiben darf).
    var colorSlot: Int?
    var photoData: Data?
    var diameter: CGFloat = 22

    // Einmal entpackt, dann behalten: ein `UIImage` aus den Bytes im Body war bei jedem Zeichnen
    // ein neues -- und jedes neue wird beim Zeichnen erneut dekodiert.
    @State private var image: UIImage?

    var body: some View {
        Circle()
            .fill(photoData == nil ? color : Color.clear)
            .frame(width: diameter, height: diameter)
            .overlay {
                if let uiImage = image {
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
            .task(id: photoData) {
                image = photoData.flatMap(UIImage.init(data:))
            }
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
