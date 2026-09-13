import SwiftData
import SwiftUI
import UIKit

// Eine Gruppe: oben die Kasse und wer dabei ist, darunter die Buchungen -- alle, nur die noch
// offenen, oder die Beitraege je Person in einem Zeitraum. Angelegt wird ueber die Leiste unten,
// wie in den eigenen Finanzen.
struct FinanceGroupDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup

    @Query private var allTransactions: [FinanceGroupTransaction]
    @Query private var allShares: [FinanceGroupShare]
    @Query private var categoryRules: [FinanceGroupCategoryRule]

    @State private var tab: Tab = .all
    @State private var searchText = ""
    @State private var period: FinanceGroupPeriod = .thisMonth
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var customEnd = Date()
    @State private var editing: FinanceGroupTransaction?
    @State private var showingNew = false
    @State private var claiming: FinanceGroupTransaction?
    @State private var showingManagement = false

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    private enum Tab: String, CaseIterable, Identifiable {
        case all
        case open
        case contributions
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
        _categoryRules = Query(filter: #Predicate<FinanceGroupCategoryRule> { $0.groupID == groupID })
    }

    private var canEdit: Bool { directory.canEdit(group.id) }

    // Kategorien, die von selbst zugeordnet wurden (oder gar nicht): das soll man sehen und
    // bestaetigen, nicht erst in den eigenen Buchungen entdecken.
    private var automaticMappings: [String] {
        let used = Set(allTransactions.map(\.category))
        return categoryRules
            .filter { $0.isAutomatic && used.contains($0.groupCategory) }
            .sorted { $0.groupCategory.localizedStandardCompare($1.groupCategory) == .orderedAscending }
            .map { rule in
                rule.ownCategory.isEmpty
                    ? String(format: String(localized: "%@ → keine Kategorie"), rule.groupCategory)
                    : "\(rule.groupCategory) → \(rule.ownCategory)"
            }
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

    private var activeInterval: DateInterval? {
        period.interval(customStart: customStart, customEnd: customEnd)
    }

    private var contributions: [FinanceGroupLedger.Contribution] {
        let byID = Dictionary(allTransactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = allShares.compactMap { share -> FinanceGroupLedger.ShareEntry? in
            guard let transaction = byID[share.transactionID] else { return nil }
            return FinanceGroupLedger.ShareEntry(userID: share.userID, kind: transaction.kind, amount: share.amount, date: transaction.date)
        }
        return FinanceGroupLedger.contributions(entries, in: activeInterval)
    }

    var body: some View {
        let shares = sharesByTransaction
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = allTransactions.filter { transaction in
            if tab == .open, openAmount(of: transaction, shares: shares) <= 0 { return false }
            if !trimmed.isEmpty, !transaction.title.localizedCaseInsensitiveContains(trimmed) { return false }
            return true
        }

        List {
            Section {
                FinanceGroupHeader(group: group, potBalance: potBalance, members: directory.members(of: group.id))
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }

            if !automaticMappings.isEmpty {
                Section {
                    NavigationLink {
                        FinanceGroupCategoryRulesView(group: group)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Kategorien prüfen")
                                    .font(.subheadline.weight(.semibold))
                                Text(verbatim: automaticMappings.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "tag")
                                .foregroundStyle(theme.primaryAccent)
                        }
                    }
                }
            }

            Section {
                Picker("Anzeige", selection: $tab) {
                    Text("Buchungen").tag(Tab.all)
                    Text("Offen").tag(Tab.open)
                    Text("Beiträge").tag(Tab.contributions)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)

                if tab == .contributions {
                    contributionsSection
                } else if visible.isEmpty {
                    ContentUnavailableView(
                        tab == .open ? "Nichts offen" : "Keine Buchungen",
                        systemImage: tab == .open ? "checkmark.circle" : "list.bullet.rectangle",
                        description: Text(tab == .open ? "Alle Ausgaben sind aufgeteilt." : "Lege unten eine Buchung an.")
                    )
                    .frame(minHeight: 160)
                } else {
                    ForEach(visible) { transaction in
                        FinanceGroupTransactionRow(
                            transaction: transaction,
                            shares: shares[transaction.id] ?? [],
                            openAmount: openAmount(of: transaction, shares: shares),
                            currentUserID: directory.currentUserID,
                            canClaim: canEdit,
                            onClaim: { claiming = transaction }
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard canEdit else { return }
                            editing = transaction
                        }
                    }
                    .onDelete { offsets in
                        guard canEdit else { return }
                        delete(offsets.compactMap { visible.indices.contains($0) ? visible[$0] : nil })
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingManagement = true
                } label: {
                    Image(systemName: "person.2")
                }
                .accessibilityLabel("Gruppe verwalten")
            }
        }
        .safeAreaInset(edge: .bottom) { actionBar }
        .sheet(isPresented: $showingNew) {
            FinanceGroupTransactionEditor(group: group, transaction: nil)
        }
        .sheet(item: $editing) { transaction in
            FinanceGroupTransactionEditor(group: group, transaction: transaction)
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

    // Dieselbe Leiste wie in der Finanzuebersicht: Suche links, der Knopf rechts.
    private var actionBar: some View {
        HStack(spacing: InputBarStyle.barSpacing) {
            FinanceSearchField(text: $searchText)
                .inputFieldSurface()

            AccentCircleButton(systemImage: "plus", accent: theme.primaryAccent, isEnabled: canEdit) {
                showingNew = true
            }
            .accessibilityLabel("Buchung hinzufügen")
        }
        .inputBarContainer()
    }

    @ViewBuilder
    private var contributionsSection: some View {
        Picker("Zeitraum", selection: $period) {
            ForEach(FinanceGroupPeriod.allCases) { option in
                Text(option.title).tag(option)
            }
        }

        if period == .custom {
            DatePicker("Von", selection: $customStart, displayedComponents: .date)
            DatePicker("Bis", selection: $customEnd, displayedComponents: .date)
        }

        let rows = contributions
        if rows.isEmpty {
            Text("In diesem Zeitraum hat niemand etwas getragen.")
                .foregroundStyle(.secondary)
        } else {
            ForEach(rows, id: \.userID) { contribution in
                HStack(spacing: 12) {
                    ShoppingParticipantAvatar(
                        displayName: name(of: contribution.userID),
                        identityKey: contribution.userID.uuidString,
                        colorSlot: people.colorSlot(for: contribution.userID),
                        photoData: people.photo(for: contribution.userID),
                        diameter: 28
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(of: contribution.userID))
                            .font(.headline)
                        Text(contributionDetail(contribution))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(contribution.total, format: .currency(code: "EUR"))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                }
                .padding(.vertical, 2)
            }

            let total = rows.reduce(0) { $0 + $1.total }
            LabeledContent("Gesamt", value: total.formatted(.currency(code: "EUR")))
                .font(.subheadline.weight(.semibold))
        }
    }

    private func contributionDetail(_ contribution: FinanceGroupLedger.Contribution) -> String {
        var parts: [String] = []
        if contribution.paid > 0 {
            parts.append(String(format: String(localized: "%@ an Ausgaben"), contribution.paid.formatted(.currency(code: "EUR"))))
        }
        if contribution.contributed > 0 {
            parts.append(String(format: String(localized: "%@ eingezahlt"), contribution.contributed.formatted(.currency(code: "EUR"))))
        }
        return parts.joined(separator: " · ")
    }

    private func name(of userID: UUID) -> String {
        if people.isCurrentUser(userID) || userID == directory.currentUserID { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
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

// Die Zeitraeume fuer die Beitraege -- dieselben, die man in den Finanzen erwartet, dazu ein
// eigener.
nonisolated enum FinanceGroupPeriod: String, CaseIterable, Identifiable, Sendable {
    case thisMonth
    case lastMonth
    case thisYear
    case all
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisMonth: String(localized: "Dieser Monat")
        case .lastMonth: String(localized: "Letzter Monat")
        case .thisYear: String(localized: "Dieses Jahr")
        case .all: String(localized: "Gesamt")
        case .custom: String(localized: "Eigener Zeitraum")
        }
    }

    func interval(customStart: Date, customEnd: Date, now: Date = Date(), calendar: Calendar = .current) -> DateInterval? {
        switch self {
        case .thisMonth:
            return calendar.dateInterval(of: .month, for: now)
        case .lastMonth:
            guard let previous = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
            return calendar.dateInterval(of: .month, for: previous)
        case .thisYear:
            return calendar.dateInterval(of: .year, for: now)
        case .all:
            return nil
        case .custom:
            let start = calendar.startOfDay(for: customStart)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: customEnd)) ?? customEnd
            return end > start ? DateInterval(start: start, end: end) : nil
        }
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
    let canClaim: Bool
    let onClaim: () -> Void

    private let people = ShoppingMemberDirectory.shared

    private var isIncome: Bool { transaction.kind == .income }

    private var ownShare: Double {
        shares.filter { $0.userID == currentUserID }.reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isIncome ? "arrow.down.circle" : "arrow.up.circle")
                .foregroundStyle(isIncome ? theme.incomeColor : theme.expenseColor)
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(transaction.title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(splitSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if openAmount > 0, canClaim {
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
                } else if openAmount > 0 {
                    Text("Offen: \(openAmount.formatted(.currency(code: "EUR")))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.expenseColor)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(isIncome ? transaction.amount : -transaction.amount, format: .currency(code: "EUR"))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isIncome ? theme.incomeColor : Color.primary)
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
        if !isIncome, transaction.potAmount > 0 {
            parts.append(String(format: String(localized: "Kasse %@"), transaction.potAmount.formatted(.currency(code: "EUR"))))
        }
        for share in shares.sorted(by: { $0.createdAt < $1.createdAt }) where share.amount > 0 {
            let name = people.isCurrentUser(share.userID)
                ? String(localized: "Du")
                : (people.displayName(for: share.userID) ?? String(localized: "Mitglied"))
            parts.append("\(name) \(share.amount.formatted(.currency(code: "EUR")))")
        }
        if parts.isEmpty {
            return isIncome ? String(localized: "In die Kasse") : String(localized: "Noch nicht aufgeteilt")
        }
        return parts.joined(separator: " · ")
    }
}
