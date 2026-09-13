import SwiftData
import SwiftUI
import UIKit

// Eine Gruppe: oben die Kasse und wer dabei ist, darunter die Buchungen -- alle oder nur die,
// von denen noch etwas offen ist. Was offen ist, kann jedes Mitglied selbst uebernehmen.
struct FinanceGroupDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup

    @Query private var allTransactions: [FinanceGroupTransaction]
    @Query private var allShares: [FinanceGroupShare]

    @State private var tab: Tab = .all
    @State private var editingExpense: FinanceGroupTransaction?
    @State private var showingNewExpense = false
    @State private var showingDeposit = false
    @State private var claiming: FinanceGroupTransaction?
    @State private var showingManagement = false

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    private enum Tab: String, CaseIterable, Identifiable {
        case all
        case open
        var id: String { rawValue }
    }

    init(group: FinanceGroup) {
        self.group = group
        let groupID = group.id
        _allTransactions = Query(
            filter: #Predicate<FinanceGroupTransaction> { $0.groupID == groupID },
            sort: \.date,
            order: .reverse
        )
        _allShares = Query(filter: #Predicate<FinanceGroupShare> { $0.groupID == groupID })
    }

    private var sharesByTransaction: [UUID: [FinanceGroupShare]] {
        Dictionary(grouping: allShares, by: \.transactionID)
    }

    private var potBalance: Double {
        FinanceGroupLedger.potBalance(
            allTransactions.map { FinanceGroupLedger.Entry(kind: $0.kind, amount: $0.amount, potAmount: $0.potAmount) }
        )
    }

    private func openAmount(of transaction: FinanceGroupTransaction, shares: [UUID: [FinanceGroupShare]]) -> Double {
        guard transaction.kind == .expense else { return 0 }
        return FinanceGroupLedger.openAmount(
            amount: transaction.amount,
            potAmount: transaction.potAmount,
            shares: (shares[transaction.id] ?? []).map(\.amount)
        )
    }

    var body: some View {
        let shares = sharesByTransaction
        let visible = tab == .open
            ? allTransactions.filter { openAmount(of: $0, shares: shares) > 0 }
            : allTransactions

        List {
            Section {
                FinanceGroupHeader(group: group, potBalance: potBalance, members: directory.members(of: group.id))
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }

            Section {
                Picker("Anzeige", selection: $tab) {
                    Text("Buchungen").tag(Tab.all)
                    Text("Offen").tag(Tab.open)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)

                if visible.isEmpty {
                    ContentUnavailableView(
                        tab == .open ? "Nichts offen" : "Keine Buchungen",
                        systemImage: tab == .open ? "checkmark.circle" : "list.bullet.rectangle",
                        description: Text(tab == .open ? "Alle Ausgaben sind aufgeteilt." : "Lege eine Ausgabe an oder zahle in die Kasse ein.")
                    )
                    .frame(minHeight: 160)
                } else {
                    ForEach(visible) { transaction in
                        FinanceGroupTransactionRow(
                            transaction: transaction,
                            shares: shares[transaction.id] ?? [],
                            openAmount: openAmount(of: transaction, shares: shares),
                            currentUserID: directory.currentUserID,
                            onClaim: { claiming = transaction }
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard transaction.kind == .expense else { return }
                            editingExpense = transaction
                        }
                    }
                    .onDelete { offsets in
                        delete(offsets.compactMap { visible.indices.contains($0) ? visible[$0] : nil })
                    }
                }
            }
        }
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingNewExpense = true
                    } label: {
                        Label("Ausgabe", systemImage: "cart")
                    }
                    Button {
                        showingDeposit = true
                    } label: {
                        Label("Einzahlung in die Kasse", systemImage: "tray.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingManagement = true
                } label: {
                    Image(systemName: "person.2")
                }
            }
        }
        .sheet(isPresented: $showingNewExpense) {
            FinanceGroupExpenseEditor(group: group, transaction: nil)
        }
        .sheet(item: $editingExpense) { transaction in
            FinanceGroupExpenseEditor(group: group, transaction: transaction)
        }
        .sheet(isPresented: $showingDeposit) {
            FinanceGroupDepositEditor(group: group)
        }
        .sheet(item: $claiming) { transaction in
            FinanceGroupClaimSheet(
                group: group,
                transaction: transaction,
                openAmount: openAmount(of: transaction, shares: sharesByTransaction)
            )
        }
        .sheet(isPresented: $showingManagement) {
            FinanceGroupManagementView(group: group)
        }
        .refreshable {
            await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
        }
    }

    private func delete(_ transactions: [FinanceGroupTransaction]) {
        let shares = sharesByTransaction
        for transaction in transactions {
            for share in shares[transaction.id] ?? [] {
                modelContext.delete(share)
            }
            modelContext.delete(transaction)
        }
        try? modelContext.save()
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }
}

private struct FinanceGroupHeader: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let group: FinanceGroup
    let potBalance: Double
    let members: [RemoteFinanceGroupMember]

    private let people = ShoppingMemberDirectory.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kasse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(potBalance, format: .currency(code: "EUR"))
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(potBalance < 0 ? theme.expenseColor : .primary)
                }
                Spacer()
                Text(group.emoji.isEmpty ? "👥" : group.emoji)
                    .font(.largeTitle)
            }

            if !members.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(members, id: \.userID) { member in
                            HStack(spacing: 6) {
                                ShoppingParticipantAvatar(
                                    displayName: name(of: member.userID),
                                    identityKey: member.userID.uuidString,
                                    colorSlot: people.colorSlot(for: member.userID),
                                    photoData: people.photo(for: member.userID),
                                    diameter: 24
                                )
                                Text(name(of: member.userID))
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.1), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func name(of userID: UUID) -> String {
        if people.isCurrentUser(userID) { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }
}

private struct FinanceGroupTransactionRow: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    let transaction: FinanceGroupTransaction
    let shares: [FinanceGroupShare]
    let openAmount: Double
    let currentUserID: UUID?
    let onClaim: () -> Void

    private let people = ShoppingMemberDirectory.shared

    private var ownShare: Double {
        shares.filter { $0.userID == currentUserID }.reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: transaction.kind == .deposit ? "tray.and.arrow.down" : "cart")
                .foregroundStyle(transaction.kind == .deposit ? theme.incomeColor : theme.primaryAccent)
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(transaction.kind == .deposit ? String(localized: "Einzahlung") : transaction.title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if transaction.kind == .expense {
                    Text(splitSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if openAmount > 0 {
                    Button(action: onClaim) {
                        Label {
                            Text("Offen: \(openAmount.formatted(.currency(code: "EUR"))) – übernehmen")
                        } icon: {
                            Image(systemName: "hand.raised")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .tint(theme.expenseColor)
                    .padding(.top, 2)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(transaction.amount, format: .currency(code: "EUR"))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(transaction.kind == .deposit ? theme.incomeColor : Color.primary)
                if ownShare > 0 {
                    Text("Du: \(ownShare.formatted(.currency(code: "EUR")))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        var parts = [transaction.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))]
        if let creator = transaction.createdBy {
            parts.append(people.isCurrentUser(creator) ? String(localized: "von dir") : String(format: String(localized: "von %@"), people.displayName(for: creator) ?? String(localized: "Mitglied")))
        }
        if !transaction.category.isEmpty {
            parts.append(transaction.category)
        }
        return parts.joined(separator: " · ")
    }

    private var splitSummary: String {
        var parts: [String] = []
        if transaction.potAmount > 0 {
            parts.append(String(format: String(localized: "Kasse %@"), transaction.potAmount.formatted(.currency(code: "EUR"))))
        }
        for share in shares.sorted(by: { $0.createdAt < $1.createdAt }) where share.amount > 0 {
            let name = people.isCurrentUser(share.userID)
                ? String(localized: "Du")
                : (people.displayName(for: share.userID) ?? String(localized: "Mitglied"))
            parts.append("\(name) \(share.amount.formatted(.currency(code: "EUR")))")
        }
        return parts.isEmpty ? String(localized: "Noch nicht aufgeteilt") : parts.joined(separator: " · ")
    }
}
