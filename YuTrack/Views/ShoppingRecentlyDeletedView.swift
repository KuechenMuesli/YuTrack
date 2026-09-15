import SwiftData
import SwiftUI

// Was vom Zettel verschwunden ist -- abgehakt beim Einkaufen oder weggewischt --, 30 Tage lang.
// Nach links wischen entfernt endgueltig, nach rechts holt zurueck.
struct ShoppingRecentlyDeletedView: View {
    let list: ShoppingList
    let canEdit: Bool
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.measurementSystem) private var measurementSystem
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var allItems: [ShoppingListItem]
    @State private var showingPurgeConfirmation = false

    private var items: [ShoppingListItem] {
        allItems
            .filter { $0.list?.id == list.id && $0.deletedAt != nil }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView(
                        "Nichts gelöscht",
                        systemImage: "trash",
                        description: Text("Abgehakte und gelöschte Artikel bleiben hier 30 Tage und lassen sich zurückholen.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(items) { item in
                                row(for: item)
                            }
                        } footer: {
                            Text("Abgehakte und gelöschte Artikel bleiben hier 30 Tage und lassen sich zurückholen. Nach rechts wischen holt zurück, nach links entfernt endgültig.")
                        }

                        if canEdit {
                            Section {
                                DestructiveRowButton(title: "Alle endgültig löschen", systemImage: "trash") {
                                    showingPurgeConfirmation = true
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Zuletzt gelöscht")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .confirmationDialog(
                "Alle \(items.count) Artikel endgültig löschen?",
                isPresented: $showingPurgeConfirmation,
                titleVisibility: .visible
            ) {
                Button("Endgültig löschen", role: .destructive, action: purgeAll)
            } message: {
                Text("Das lässt sich nicht rückgängig machen.")
            }
        }
    }

    private func row(for item: ShoppingListItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "trash")
                .foregroundStyle(item.isCompleted ? theme.primaryAccent : Color.secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                Text(detail(for: item))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if canEdit {
                Button {
                    restore(item)
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Zurückholen")
            }
        }
        .swipeActions(edge: .leading) {
            if canEdit {
                Button {
                    restore(item)
                } label: {
                    Label("Zurückholen", systemImage: "arrow.uturn.backward")
                }
                .tint(theme.primaryAccent)
            }
        }
        .swipeActions(edge: .trailing) {
            if canEdit {
                Button(role: .destructive) {
                    purge(item)
                } label: {
                    Label("Endgültig löschen", systemImage: "trash")
                }
                .tint(theme.destructiveColor)
            }
        }
    }

    private func detail(for item: ShoppingListItem) -> String {
        let quantity = ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit, system: measurementSystem)
        let when = item.deletedAt.map { $0.formatted(DateDisplay.styled(.dateTime.day().month().hour().minute(), format: dateDisplayFormat)) } ?? ""
        let what = item.isCompleted ? String(localized: "Abgehakt") : String(localized: "Gelöscht")
        return [quantity, "\(what) \(when)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func restore(_ item: ShoppingListItem) {
        withAnimation {
            ShoppingRecentlyDeleted.restore(item)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onChange()
    }

    private func purge(_ item: ShoppingListItem) {
        withAnimation {
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func purgeAll() {
        withAnimation {
            for item in items {
                modelContext.delete(item)
            }
        }
        try? modelContext.save()
    }
}
