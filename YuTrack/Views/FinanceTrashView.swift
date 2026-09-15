import SwiftData
import SwiftUI

// Die Zeile in der Finanzuebersicht -- nur da, wenn es etwas zurueckzuholen gibt.
struct FinanceTrashLink: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Query(sort: \FinanceTrashEntry.deletedAt, order: .reverse) private var entries: [FinanceTrashEntry]

    var body: some View {
        if !entries.isEmpty {
            NavigationLink {
                FinanceTrashView()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "trash")
                        .foregroundStyle(theme.primaryAccent)
                    Text("Zuletzt gelöscht")
                    Spacer(minLength: 8)
                    Text(entries.count == 1 ? String(localized: "1 Buchung") : String(format: String(localized: "%lld Buchungen"), entries.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// Geloeschte Buchungen -- eigene und die aus Gruppen --, 30 Tage lang. Nach rechts wischen holt
// zurueck, nach links entfernt endgueltig.
struct FinanceTrashView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Query(sort: \FinanceTrashEntry.deletedAt, order: .reverse) private var entries: [FinanceTrashEntry]
    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]
    @State private var showingPurgeConfirmation = false
    @State private var restoreFailed = false

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "Nichts gelöscht",
                    systemImage: "trash",
                    description: Text("Gelöschte Buchungen bleiben hier 30 Tage und lassen sich zurückholen.")
                )
            } else {
                List {
                    Section {
                        ForEach(entries) { entry in
                            row(for: entry)
                        }
                    } footer: {
                        Text("Gelöschte Buchungen bleiben hier 30 Tage und lassen sich zurückholen. Nach rechts wischen holt zurück, nach links entfernt endgültig.")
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
            "Alle \(entries.count) Buchungen endgültig löschen?",
            isPresented: $showingPurgeConfirmation,
            titleVisibility: .visible
        ) {
            Button("Endgültig löschen", role: .destructive, action: purgeAll)
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
        .alert("Zurückholen nicht möglich", isPresented: $restoreFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Die Gruppe dieser Buchung gibt es nicht mehr. Die Buchung lässt sich nur noch endgültig löschen.")
        }
        .onAppear {
            FinanceTrash.purgeExpired(in: modelContext)
        }
    }

    private func row(for entry: FinanceTrashEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? String(localized: "Ohne Titel") : entry.title)
                Text(detail(for: entry))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(entry.amount, format: .currency(code: "EUR"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(entry.amount >= 0 ? theme.primaryAccent : Color.primary)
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

    private func detail(for entry: FinanceTrashEntry) -> String {
        var parts: [String] = []
        if let groupID = entry.groupID {
            let group = groups.first { $0.id == groupID }
            parts.append(group.map { "\($0.emoji) \($0.name)" } ?? String(localized: "Gruppe"))
        }
        if !entry.category.isEmpty {
            parts.append(entry.category)
        }
        parts.append(entry.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
        parts.append(String(format: String(localized: "Gelöscht %@"), entry.deletedAt.formatted(DateDisplay.styled(.dateTime.day().month().hour().minute(), format: dateDisplayFormat))))
        return parts.joined(separator: " · ")
    }

    private func restore(_ entry: FinanceTrashEntry) {
        let restored = withAnimation {
            FinanceTrash.restore(entry, in: modelContext)
        }
        guard restored else {
            restoreFailed = true
            return
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            await FinanceSyncEngine.shared.pushLocalChanges(in: modelContext)
            await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext)
        }
    }

    private func purge(_ entry: FinanceTrashEntry) {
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
