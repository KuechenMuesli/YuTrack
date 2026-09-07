import SwiftUI
import UIKit

// Der Pruef-Dialog ist Teil des Features, keine Bequemlichkeit: aus dem Text auf einer Verpackung
// den Artikelnamen zu erraten geht oft daneben, und ein still angelegter falscher Artikel ist
// schlimmer als ein Tap mehr. Dieselbe Ueberlegung wie beim Diktat.
//
// Gewaehlt wird deshalb **wortweise**: der Name steht auf einer Packung ueber mehrere Zeilen
// verteilt und zwischen Werbung, und welche Teile dazugehoeren, weiss nur der Nutzer sicher.
struct ShoppingPhotoItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.measurementSystem) private var measurementSystem

    let draft: ShoppingPhotoDraft
    let accent: Color
    let onAdd: (String, Double, String) -> Void

    @State private var words: [ShoppingPhotoWord] = []
    @State private var selected: Set<Int> = []
    @State private var name = ""
    @State private var quantity: Double = 1
    @State private var unit = ShoppingUnit.defaultUnit
    @State private var isReading = true
    @FocusState private var isNameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                nameSection
                wordSection
            }
            .navigationTitle("Artikel aus Foto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") {
                        onAdd(trimmedName, max(quantity, 0.1), unit)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .task(id: draft.id) { await readLabel() }
        }
    }

    @ViewBuilder
    private var photoSection: some View {
        Section {
            if let image = UIImage(data: draft.imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 170)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private var nameSection: some View {
        Section("Artikel") {
            TextField("Artikel", text: $name)
                .focused($isNameFocused)
                .textInputAutocapitalization(.words)

            HStack(spacing: 8) {
                TextField("Menge", value: $quantity, format: .number)
                    .keyboardType(.decimalPad)
                    .frame(width: 60)

                Picker("Einheit", selection: $unit) {
                    ForEach(ShoppingUnit.quickUnits(for: measurementSystem), id: \.self) { option in
                        Text(ShoppingUnit.displayName(option)).tag(option)
                    }
                }
                .labelsHidden()
            }
        }
    }

    @ViewBuilder
    private var wordSection: some View {
        if isReading {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Etikett wird gelesen …")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } else if !words.isEmpty {
            Section {
                ShoppingPhotoWordFlow(spacing: 8) {
                    ForEach(words) { word in
                        Button {
                            toggle(word)
                        } label: {
                            Text(word.text)
                                .font(.subheadline)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    selected.contains(word.id) ? accent : Color.secondary.opacity(0.15),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected.contains(word.id) ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("Auf dem Foto erkannt")
            } footer: {
                Text("Tippe die Wörter an, die zum Artikelnamen gehören.")
            }
        }
    }

    private func toggle(_ word: ShoppingPhotoWord) {
        if selected.contains(word.id) {
            selected.remove(word.id)
        } else {
            selected.insert(word.id)
        }
        name = ShoppingPhotoLabelReader.joined(words, selected: selected)
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func readLabel() async {
        let found = await ShoppingPhotoRecognizer.words(in: draft.imageData)
        words = found
        isReading = false

        // Wer waehrend des Lesens schon getippt hat, wird nicht ueberschrieben.
        guard trimmedName.isEmpty else { return }
        selected = ShoppingPhotoLabelReader.defaultSelection(found)
        name = ShoppingPhotoLabelReader.joined(found, selected: selected)
        if name.isEmpty { isNameFocused = true }
    }
}

// Die Woerter brauchen einen Umbruch nach Breite -- ein HStack schiebt sie sonst aus dem Bild und
// ein Grid gibt allen dieselbe Spaltenbreite, obwohl "ja" und "HÄHNCHENBRUST" nebeneinanderstehen.
struct ShoppingPhotoWordFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + spacing + size.width > maxWidth {
                totalHeight += rowHeight + spacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth += rowWidth > 0 ? spacing + size.width : size.width
                rowHeight = max(rowHeight, size.height)
            }
        }

        return CGSize(width: maxWidth == .infinity ? rowWidth : maxWidth, height: totalHeight + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// Traegt beide Groessen: das Vollbild haengt am Artikel, das Vorschaubild zeigt die Zeile in der
// Liste. Nur eines davon zu setzen hiesse, dass der Artikel zwar ein Bild hat, man es aber
// nirgends sieht.
nonisolated struct ShoppingPhotoDraft: Identifiable, Sendable {
    let id = UUID()
    let imageData: Data
    let thumbnailData: Data
}
