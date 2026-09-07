import SwiftData
import SwiftUI

// Buchungen zu loeschen ist nicht rueckgaengig zu machen, deshalb raeumt hier nichts von selbst
// auf -- anders als bei doppelten Kategorien, wo ein Doppel immer ein Fehler ist. Zwei Buchungen
// mit gleichem Tag, Betrag und Titel koennen echt sein (zweimal derselbe Kaffee), also entscheidet
// der Nutzer. Gezeigt wird deshalb erst die vollstaendige Liste, entfernt wird nach Rueckfrage.
struct FinanceDuplicateCleanupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]

    @State private var showingRemovalConfirmation = false
    @State private var removedCount: Int?

    private var duplicateGroups: [FinanceDuplicateFinder.Group] {
        FinanceDuplicateFinder.groups(in: transactions.map(candidate))
    }

    // Einmal je Body-Auswertung statt bei jeder Verwendung: die Suche laeuft ueber den gesamten
    // Buchungsbestand, und der Body braucht sie an vier Stellen.
    var body: some View {
        let groups = duplicateGroups
        let removableCount = groups.reduce(0) { $0 + $1.remove.count }

        return List {
            if groups.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Keine doppelten Buchungen",
                        systemImage: "checkmark.circle",
                        description: Text("Es gibt keine Buchungen mit gleichem Datum, Betrag und Beschreibung.")
                    )
                }
            } else {
                Section {
                    ForEach(groups, id: \.keep.id) { group in
                        FinanceDuplicateGroupRow(group: group, dateDisplayFormat: dateDisplayFormat)
                    }
                } header: {
                    Text("\(groups.count) mehrfach erfasste Buchungen")
                } footer: {
                    Text("Von jeder Buchung bleibt eine erhalten – die mit den meisten Angaben, also mit Beleg oder Verknüpfung zu einer wiederkehrenden Buchung.")
                }

                Section {
                    Button(role: .destructive) {
                        showingRemovalConfirmation = true
                    } label: {
                        Label("\(removableCount) Duplikate entfernen", systemImage: "trash")
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Doppelte Buchungen")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "\(removableCount) Buchungen endgültig löschen?",
            isPresented: $showingRemovalConfirmation,
            titleVisibility: .visible
        ) {
            Button("\(removableCount) löschen", role: .destructive, action: removeDuplicates)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
        .alert("Fertig", isPresented: removalAlertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(removedCount ?? 0) doppelte Buchungen entfernt.")
        }
    }

    private var removalAlertBinding: Binding<Bool> {
        Binding(get: { removedCount != nil }, set: { if !$0 { removedCount = nil } })
    }

    private func candidate(_ transaction: Transaction) -> FinanceDuplicateFinder.Candidate {
        FinanceDuplicateFinder.Candidate(
            id: transaction.id,
            date: transaction.date,
            amount: transaction.amount,
            title: transaction.title,
            hasAttachments: !transaction.attachments.isEmpty,
            hasRecurrence: transaction.recurrenceID != nil,
            hasNotes: !transaction.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private func removeDuplicates() {
        let removableIDs = Set(duplicateGroups.flatMap { $0.remove.map(\.id) })
        guard !removableIDs.isEmpty else { return }

        for transaction in transactions where removableIDs.contains(transaction.id) {
            modelContext.delete(transaction)
        }
        try? modelContext.save()
        removedCount = removableIDs.count
    }
}

private struct FinanceDuplicateGroupRow: View {
    let group: FinanceDuplicateFinder.Group
    let dateDisplayFormat: DateDisplayFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.keep.title.isEmpty ? String(localized: "Ohne Beschreibung") : group.keep.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(group.keep.amount, format: .currency(code: "EUR"))
                    .font(.subheadline)
                    .monospacedDigit()
            }

            HStack(spacing: 6) {
                Text(group.keep.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                Text(verbatim: "·")
                Text("\(group.totalCount)× erfasst")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
