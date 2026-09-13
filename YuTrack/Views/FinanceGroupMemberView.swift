import SwiftData
import SwiftUI

// Ein Mitglied der Gruppe: was es in einem Zeitraum getragen und eingezahlt hat, sein Anteil an
// allem, wofuer es am meisten ausgegeben hat -- und darunter seine letzten Anteile. Die Rechnung
// laeuft ueber `FinanceGroupLedger`, dieselbe wie im Reiter "Beitraege".
struct FinanceGroupMemberView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup
    let userID: UUID

    @Query private var transactions: [FinanceGroupTransaction]
    @Query private var shares: [FinanceGroupShare]
    @Query private var categories: [FinanceGroupCategory]

    @State private var period: FinanceGroupPeriod = .thisMonth
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var customEnd = Date()

    private let people = ShoppingMemberDirectory.shared
    private let directory = FinanceGroupDirectory.shared

    init(group: FinanceGroup, userID: UUID) {
        self.group = group
        self.userID = userID
        let groupID = group.id
        _transactions = Query(filter: #Predicate<FinanceGroupTransaction> { $0.groupID == groupID })
        _shares = Query(filter: #Predicate<FinanceGroupShare> { $0.groupID == groupID })
        _categories = Query(filter: #Predicate<FinanceGroupCategory> { $0.groupID == groupID })
    }

    private struct ShareRow: Identifiable {
        let share: FinanceGroupShare
        let transaction: FinanceGroupTransaction
        var id: UUID { share.id }
    }

    private var name: String {
        if people.isCurrentUser(userID) { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private var interval: DateInterval? {
        period.interval(customStart: customStart, customEnd: customEnd)
    }

    private var transactionsByID: [UUID: FinanceGroupTransaction] {
        Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var emojiByCategory: [String: String] {
        Dictionary(categories.map { ($0.name, $0.emoji) }, uniquingKeysWith: { first, _ in first })
    }

    private var ownRows: [ShareRow] {
        let byID = transactionsByID
        return shares
            .filter { $0.userID == userID && $0.amount > 0 }
            .compactMap { share in byID[share.transactionID].map { ShareRow(share: share, transaction: $0) } }
            .filter { row in interval.map { $0.contains(row.transaction.date) } ?? true }
            .sorted { $0.transaction.date > $1.transaction.date }
    }

    private var contributions: [FinanceGroupLedger.Contribution] {
        let byID = transactionsByID
        let entries = shares.compactMap { share -> FinanceGroupLedger.ShareEntry? in
            guard let transaction = byID[share.transactionID] else { return nil }
            return FinanceGroupLedger.ShareEntry(userID: share.userID, kind: transaction.kind, amount: share.amount, date: transaction.date)
        }
        return FinanceGroupLedger.contributions(entries, in: interval)
    }

    private var createdCount: Int {
        transactions.filter { transaction in
            transaction.createdBy == userID && (interval.map { $0.contains(transaction.date) } ?? true)
        }.count
    }

    private var topCategories: [(category: String, amount: Double)] {
        var totals: [String: Int] = [:]
        for row in ownRows where row.transaction.kind == .expense {
            totals[row.transaction.category, default: 0] += FinanceGroupLedger.cents(row.share.amount)
        }
        return totals
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
            .prefix(3)
            .map { (category: $0.key, amount: FinanceGroupLedger.amount(cents: $0.value)) }
    }

    var body: some View {
        let contributions = contributions
        let own = contributions.first { $0.userID == userID }
        let paidByAll = contributions.reduce(0) { $0 + FinanceGroupLedger.cents($1.paid) }
        let rows = ownRows
        let emojis = emojiByCategory

        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        ShoppingParticipantAvatar(
                            displayName: name,
                            identityKey: userID.uuidString,
                            colorSlot: people.colorSlot(for: userID),
                            photoData: people.photo(for: userID),
                            diameter: 56
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name)
                                .font(.title3.weight(.semibold))
                            Text(directory.role(of: userID, in: group.id).displayName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Picker("Zeitraum", selection: $period) {
                        ForEach(FinanceGroupPeriod.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    if period == .custom {
                        DatePicker("Von", selection: $customStart, displayedComponents: .date)
                        DatePicker("Bis", selection: $customEnd, displayedComponents: .date)
                    }
                }

                Section("Zahlen") {
                    LabeledContent("An Ausgaben getragen", value: (own?.paid ?? 0).formatted(.currency(code: "EUR")))
                    LabeledContent("In die Kasse eingezahlt", value: (own?.contributed ?? 0).formatted(.currency(code: "EUR")))
                    LabeledContent("Anteil an allen Anteilen") {
                        Text(paidByAll > 0 ? Double(FinanceGroupLedger.cents(own?.paid ?? 0)) / Double(paidByAll) : 0, format: .percent.precision(.fractionLength(0)))
                    }
                    LabeledContent("Buchungen mit Anteil", value: "\(rows.count)")
                    LabeledContent("Buchungen angelegt", value: "\(createdCount)")
                }

                if !topCategories.isEmpty {
                    Section("Am meisten ausgegeben für") {
                        ForEach(topCategories, id: \.category) { entry in
                            HStack(spacing: 10) {
                                Text(emojis[entry.category] ?? "💰")
                                Text(entry.category.isEmpty ? String(localized: "Ohne Kategorie") : entry.category)
                                Spacer()
                                Text(entry.amount, format: .currency(code: "EUR"))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Letzte Anteile") {
                    if rows.isEmpty {
                        Text("In diesem Zeitraum keine Anteile.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rows.prefix(30)) { row in
                            HStack(spacing: 12) {
                                Text(emojis[row.transaction.category] ?? (row.transaction.kind == .income ? "🏦" : "💰"))
                                    .font(.title3)
                                    .frame(width: 36, height: 36)
                                    .background(Color.secondary.opacity(0.1), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.transaction.title)
                                        .font(.body)
                                    Text(subtitle(of: row.transaction))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(row.share.amount, format: .currency(code: "EUR"))
                                        .font(.body.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(row.transaction.kind == .income ? theme.incomeColor : .primary)
                                    Text("von insgesamt \(row.transaction.amount.formatted(.currency(code: "EUR")))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }

    private func subtitle(of transaction: FinanceGroupTransaction) -> String {
        var parts = [transaction.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))]
        if transaction.kind == .income {
            parts.append(String(localized: "Einzahlung"))
        } else if !transaction.category.isEmpty {
            parts.append(transaction.category)
        }
        return parts.joined(separator: " · ")
    }
}
