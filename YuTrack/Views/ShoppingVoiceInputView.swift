import SwiftData
import SwiftUI
import UIKit

struct ShoppingVoiceInputView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var allItems: [ShoppingListItem]
    @Query(sort: \ShoppingCategoryRule.updatedAt, order: .reverse) private var categoryRules: [ShoppingCategoryRule]
    @Query(sort: \CustomFoodRecipe.createdAt, order: .reverse) private var recipes: [CustomFoodRecipe]

    let onConfirm: ([ShoppingItemParser.Result]) -> Void

    private var knownItems: [ShoppingKnownItem] {
        ShoppingKnownItemBuilder.build(
            items: allItems,
            categoryRules: categoryRules,
            recipeNames: recipes.map(\.name)
        )
    }

    @State private var recognizer = ShoppingVoiceRecognizer()
    @State private var items: [ShoppingItemParser.Result] = []
    @State private var isReviewing = false
    @State private var isPulsing = false
    @State private var isInterpreting = false

    private var theme: AppTheme {
        settings.first?.theme ?? .standard
    }

    private var isFinalizing: Bool {
        recognizer.state == .finishing || isInterpreting
    }

    private var canConfirm: Bool {
        items.contains { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isReviewing {
                    reviewList
                } else {
                    recordingScreen
                }
            }
            .navigationTitle(isReviewing ? "Erkannte Artikel" : "Diktieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        recognizer.cancel()
                        dismiss()
                    }
                }

                if isReviewing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Hinzufügen") { confirm() }
                            .disabled(!canConfirm)
                    }
                }
            }
            .task {
                guard !isReviewing else { return }
                recognizer.vocabulary = ShoppingKnownItemBuilder.prioritized(knownItems).map(\.name)
                await recognizer.start()
                isPulsing = true
            }
        }
        .onDisappear { recognizer.cancel() }
    }

    private var recordingScreen: some View {
        VStack(spacing: 24) {
            Spacer()

            ZStack {
                Circle()
                    .fill(theme.primaryAccent.opacity(0.15))
                    .frame(width: 132, height: 132)
                    .scaleEffect(isPulsing && recognizer.state == .recording ? 1.15 : 0.95)
                    .animation(
                        .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                        value: isPulsing && recognizer.state == .recording
                    )

                Image(systemName: isFinalizing ? "waveform" : "mic.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(theme.primaryAccent)
                    .symbolEffect(.variableColor, isActive: isFinalizing)
            }

            if let errorMessage = recognizer.errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 32)
            } else {
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text(recognizer.transcript.isEmpty ? String(localized: "„Tomaten, Gurken 3 Stück, 4 Bananen…“") : recognizer.transcript)
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(recognizer.transcript.isEmpty ? .secondary : .primary)
                    .padding(.horizontal, 28)
                    .animation(.easeOut(duration: 0.15), value: recognizer.transcript)
            }

            Spacer()

            VStack(spacing: 12) {
                if !recognizer.isBusy && !isInterpreting {
                    Button {
                        resumeRecording()
                    } label: {
                        Label(
                            recognizer.transcript.isEmpty ? "Nochmal aufnehmen" : "Weiter aufnehmen",
                            systemImage: recognizer.transcript.isEmpty ? "arrow.counterclockwise" : "mic.badge.plus"
                        )
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    Task { await finishRecording() }
                } label: {
                    Label("Fertig", systemImage: "checkmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.primaryAccent)
                .disabled(recognizer.transcript.isEmpty || isFinalizing)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var statusText: String {
        if isInterpreting {
            return String(localized: "Artikel werden erkannt…")
        }

        switch recognizer.state {
        case .preparing: return String(localized: "Mikrofon wird vorbereitet…")
        case .recording: return String(localized: "Sprich jetzt – Denkpausen sind kein Problem")
        case .finishing: return String(localized: "Wird ausgewertet…")
        case .idle, .unavailable: return String(localized: "Aufnahme beendet")
        }
    }

    private var reviewList: some View {
        List {
            Section {
                ForEach($items) { $item in
                    ShoppingVoiceItemRow(item: $item)
                }
                .onDelete { offsets in
                    items.remove(atOffsets: offsets)
                }
            } header: {
                Text("\(items.count) Artikel")
            } footer: {
                Text("Streich nach links, um einen Artikel zu entfernen. Die Kategorie wird beim Hinzufügen automatisch bestimmt.")
            }

            if !recognizer.transcript.isEmpty {
                Section("Erkannter Text") {
                    Text(recognizer.transcript)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    restartRecording()
                } label: {
                    Label("Nochmal aufnehmen", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private func finishRecording() async {
        await recognizer.stop()

        let transcript = recognizer.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else { return }

        isInterpreting = true
        let parsed = await ShoppingUtteranceInterpreter.interpret(transcript, knownItems: knownItems)
        isInterpreting = false

        items = parsed.isEmpty
            ? [ShoppingItemParser.Result(name: transcript, quantity: 1, unit: ShoppingUnit.defaultUnit)]
            : parsed
        withAnimation(.easeInOut(duration: 0.2)) {
            isReviewing = true
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func resumeRecording() {
        Task {
            await recognizer.start()
            isPulsing = true
        }
    }

    private func restartRecording() {
        recognizer.cancel()
        items = []
        withAnimation(.easeInOut(duration: 0.2)) {
            isReviewing = false
        }
        Task {
            await recognizer.start()
            isPulsing = true
        }
    }

    private func confirm() {
        let cleaned = items
            .map { item in
                ShoppingItemParser.Result(
                    name: item.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    quantity: max(item.quantity, 0.1),
                    unit: ShoppingUnit.canonical(item.unit)
                )
            }
            .filter { !$0.name.isEmpty }

        guard !cleaned.isEmpty else { return }
        onConfirm(cleaned)
        dismiss()
    }
}

private struct ShoppingVoiceItemRow: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Binding var item: ShoppingItemParser.Result

    private var displayedUnit: String {
        ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).unit
    }

    private var unitOptions: [String] {
        var options = ShoppingUnit.quickUnits(for: measurementSystem)
        if !options.contains(displayedUnit) {
            options.insert(displayedUnit, at: 0)
        }
        return options
    }

    private var editedQuantity: Binding<Double?> {
        Binding(
            get: { ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).quantity },
            set: { newValue in
                let unit = displayedUnit
                item.quantity = max(newValue ?? 1, 0.1)
                item.unit = unit
            }
        )
    }

    private var editedUnit: Binding<String> {
        Binding(
            get: { displayedUnit },
            set: { newUnit in
                item.quantity = ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).quantity
                item.unit = newUnit
            }
        )
    }

    var body: some View {
        HStack(spacing: 10) {
            TextField("Artikel", text: $item.name)
                .font(.body.weight(.medium))

            SelectAllDecimalField(
                placeholder: "Menge",
                value: editedQuantity,
                onValueChange: {}
            )
            .frame(width: 56, height: 32)

            Picker("Einheit", selection: editedUnit) {
                ForEach(unitOptions, id: \.self) { unit in
                    Text(ShoppingUnit.displayName(unit)).tag(unit)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }
}
