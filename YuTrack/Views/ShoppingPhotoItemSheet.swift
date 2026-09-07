import SwiftUI
import UIKit

// Der Pruef-Dialog ist Teil des Features, keine Bequemlichkeit: aus dem Text auf einer Verpackung
// den Artikelnamen zu erraten geht oft daneben, und ein still angelegter falscher Artikel ist
// schlimmer als ein Tap mehr. Dieselbe Ueberlegung wie beim Diktat.
struct ShoppingPhotoItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.measurementSystem) private var measurementSystem

    let imageData: Data
    let accent: Color
    let onAdd: (String, Double, String, Data) -> Void

    @State private var candidates: [String] = []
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
                Section {
                    if let image = UIImage(data: imageData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                Section {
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
                } header: {
                    Text("Artikel")
                }

                // Vorschlaege statt Automatik: der erste ist meist richtig, aber eben nur meist.
                if isReading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Etikett wird gelesen …")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if !candidates.isEmpty {
                    Section("Auf dem Foto erkannt") {
                        ForEach(candidates, id: \.self) { candidate in
                            Button {
                                name = candidate
                                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
                            } label: {
                                HStack {
                                    Text(candidate)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if candidate == trimmedName {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Artikel aus Foto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") {
                        onAdd(trimmedName, max(quantity, 0.1), unit, imageData)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .task {
                candidates = await ShoppingPhotoRecognizer.candidates(in: imageData)
                isReading = false
                // Den besten Treffer vorbelegen, aber nur solange nichts eingetippt wurde --
                // wer waehrend des Lesens schon zu tippen begonnen hat, wird nicht ueberschrieben.
                if trimmedName.isEmpty, let best = candidates.first {
                    name = best
                } else if candidates.isEmpty {
                    isNameFocused = true
                }
            }
        }
    }
}

nonisolated struct ShoppingPhotoDraft: Identifiable, Sendable {
    let id = UUID()
    let imageData: Data
}
