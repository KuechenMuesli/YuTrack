import SwiftData
import SwiftUI

// Die Zeile im Kalorienbereich -- nur da, wenn es etwas zurueckzuholen gibt.
struct NutritionTrashLink: View {
    @Query(sort: \NutritionTrashEntry.deletedAt, order: .reverse) private var entries: [NutritionTrashEntry]

    var body: some View {
        if !entries.isEmpty {
            NavigationLink {
                NutritionTrashView()
            } label: {
                HStack(spacing: 8) {
                    Label("Zuletzt gelöscht", systemImage: "trash")
                    Spacer(minLength: 8)
                    Text(entries.count == 1 ? String(localized: "1 Eintrag") : String(format: String(localized: "%lld Einträge"), entries.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// Geloeschte Essens-Eintraege, 30 Tage lang. Nach rechts wischen holt zurueck, nach links
// entfernt endgueltig -- dasselbe Blatt wie bei den Finanzen.
struct NutritionTrashView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Query(sort: \NutritionTrashEntry.deletedAt, order: .reverse) private var entries: [NutritionTrashEntry]
    @State private var showingPurgeConfirmation = false

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "Nichts gelöscht",
                    systemImage: "trash",
                    description: Text("Gelöschte Einträge bleiben hier 30 Tage und lassen sich zurückholen.")
                )
            } else {
                List {
                    Section {
                        ForEach(entries) { entry in
                            row(for: entry)
                        }
                    } footer: {
                        Text("Gelöschte Einträge bleiben hier 30 Tage und lassen sich zurückholen. Nach rechts wischen holt zurück, nach links entfernt endgültig.")
                    }

                    Section {
                        DestructiveRowButton(title: "Alle endgültig löschen", systemImage: "trash") {
                            showingPurgeConfirmation = true
                        }
                    }
                }
            }
        }
        .navigationTitle("Zuletzt gelöscht")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Alle \(entries.count) Einträge endgültig löschen?",
            isPresented: $showingPurgeConfirmation,
            titleVisibility: .visible
        ) {
            Button("Endgültig löschen", role: .destructive, action: purgeAll)
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
        .onAppear {
            NutritionTrash.purgeExpired(in: modelContext)
        }
    }

    private func row(for entry: NutritionTrashEntry) -> some View {
        HStack(spacing: 12) {
            Text(entry.icon ?? "🍽️")
                .font(.title2)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                Text(detail(for: entry))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(entry.calories) kcal")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()

            Button {
                restore(entry)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Zurückholen")
        }
        .swipeActions(edge: .leading) {
            Button {
                restore(entry)
            } label: {
                Label("Zurückholen", systemImage: "arrow.uturn.backward")
            }
            .tint(theme.primaryAccent)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                purge(entry)
            } label: {
                Label("Endgültig löschen", systemImage: "trash")
            }
            .tint(theme.destructiveColor)
        }
    }

    private func detail(for entry: NutritionTrashEntry) -> String {
        let eaten = entry.date.formatted(DateDisplay.styled(.dateTime.day().month().hour().minute(), format: dateDisplayFormat))
        let deleted = entry.deletedAt.formatted(DateDisplay.styled(.dateTime.day().month().hour().minute(), format: dateDisplayFormat))
        return "\(eaten) · " + String(format: String(localized: "Gelöscht %@"), deleted)
    }

    private func restore(_ entry: NutritionTrashEntry) {
        withAnimation {
            NutritionTrash.restore(entry, in: modelContext)
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await NutritionSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }

    private func purge(_ entry: NutritionTrashEntry) {
        withAnimation {
            modelContext.delete(entry)
        }
        try? modelContext.save()
    }

    private func purgeAll() {
        withAnimation {
            for entry in entries {
                modelContext.delete(entry)
            }
        }
        try? modelContext.save()
    }
}
