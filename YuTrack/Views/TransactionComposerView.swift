import SwiftData
import SwiftUI

struct TransactionDraft: Equatable {
    var type: TransactionType = .expense
    var cents: Int = 0
    var title: String = ""
    var date: Date = Date()
    var notes: String = ""
    var categoryName: String?
    var savingsPotID: UUID?
    var attachments: [PendingReceiptAttachment] = []

    static func == (lhs: TransactionDraft, rhs: TransactionDraft) -> Bool {
        lhs.type == rhs.type
            && lhs.cents == rhs.cents
            && lhs.title == rhs.title
            && lhs.date == rhs.date
            && lhs.notes == rhs.notes
            && lhs.categoryName == rhs.categoryName
            && lhs.savingsPotID == rhs.savingsPotID
            && lhs.attachments.map(\.id) == rhs.attachments.map(\.id)
    }
}

struct TransactionGroupSwitch {
    let choices: [FinanceGroup]
    let current: FinanceGroup?
    let onSelect: (FinanceGroup?, TransactionDraft) -> Void
}

struct TransactionComposerView: View {
    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]

    private let receipt: ReceiptDraft?
    private let prefill: TransactionPrefill?
    private let defaultGroupID: UUID?

    @State private var draft: TransactionDraft?
    @State private var chosenGroupID: UUID?
    @State private var hasChosen = false

    private let directory = FinanceGroupDirectory.shared

    init(receipt: ReceiptDraft? = nil, prefill: TransactionPrefill? = nil, defaultGroupID: UUID? = nil) {
        self.receipt = receipt
        self.prefill = prefill
        self.defaultGroupID = defaultGroupID ?? prefill?.groupID
    }

    private var editableGroups: [FinanceGroup] {
        groups.filter { directory.canEdit($0.id) }
    }

    // Bis jemand selbst waehlt, gilt die Vorgabe -- und zwar schon beim ersten Zeichnen, nicht
    // erst nach einem `onAppear`: sonst blitzte die eigene Maske auf, bevor die der Gruppe kommt.
    private var selectedGroup: FinanceGroup? {
        let groupID = hasChosen ? chosenGroupID : defaultGroupID
        guard let groupID else { return nil }
        return editableGroups.first { $0.id == groupID }
    }

    private var groupSwitch: TransactionGroupSwitch? {
        guard !editableGroups.isEmpty else { return nil }
        return TransactionGroupSwitch(choices: editableGroups, current: selectedGroup) { group, currentDraft in
            draft = currentDraft
            chosenGroupID = group?.id
            hasChosen = true
        }
    }

    var body: some View {
        Group {
            if let selectedGroup {
                FinanceGroupTransactionEditor(
                    group: selectedGroup,
                    transaction: nil,
                    draft: draft ?? initialDraft,
                    groupSwitch: groupSwitch
                )
                .id(selectedGroup.id)
            } else {
                AddTransactionView(
                    receipt: draft == nil ? receipt : nil,
                    prefill: prefill,
                    draft: draft,
                    groupSwitch: groupSwitch
                )
            }
        }
    }

    private var initialDraft: TransactionDraft {
        var draft = TransactionDraft()
        if let receipt {
            draft.cents = Int((abs(receipt.suggestion.amount ?? 0) * 100).rounded())
            draft.title = receipt.suggestion.title ?? ""
            draft.categoryName = receipt.suggestion.categoryName
            draft.attachments = [
                PendingReceiptAttachment(data: receipt.data, fileName: receipt.fileName, typeIdentifier: receipt.typeIdentifier)
            ]
        } else if let prefill {
            draft.title = prefill.title
            draft.categoryName = prefill.categoryName
            draft.savingsPotID = prefill.savingsPotID
        }
        return draft
    }
}

struct TransactionGroupPickerRow: View {
    let groupSwitch: TransactionGroupSwitch
    let currentDraft: () -> TransactionDraft

    var body: some View {
        Section {
            Picker("Gruppe", selection: selection) {
                Text("Keine").tag(UUID?.none)
                ForEach(groupSwitch.choices) { group in
                    Text(verbatim: "\(group.emoji.isEmpty ? "👥" : group.emoji) \(group.name)").tag(Optional(group.id))
                }
            }
            .pickerStyle(.menu)
        } footer: {
            if groupSwitch.current != nil {
                Text("Eine Gruppenbuchung sehen alle Mitglieder. Dein Anteil landet als Buchung in deinen Finanzen.")
            }
        }
    }

    private var selection: Binding<UUID?> {
        Binding(
            get: { groupSwitch.current?.id },
            set: { newID in
                guard newID != groupSwitch.current?.id else { return }
                let group = groupSwitch.choices.first { $0.id == newID }
                groupSwitch.onSelect(group, currentDraft())
            }
        )
    }
}
