import SwiftData
import SwiftUI
import UIKit

// Eine Gruppe, aufgebaut wie die Finanzuebersicht: oben die Kasse und wer dabei ist, darunter
// die Uebersicht mit Zeitraum, Kennzahlen und einem Dreierschalter (Beitraege, Kategorien,
// Zeitraeume), darunter **immer** die Buchungen. Was im Diagramm angetippt wird -- eine
// Kategorie, ein Zeitabschnitt, eine Person -- grenzt die Liste ein, wie in den eigenen
// Finanzen; der Filterdialog ist derselbe. Offene Ausgaben stehen angepinnt ganz oben, farbig
// abgesetzt, unabhaengig vom Zeitraum: sie warten auf jemanden.
struct FinanceGroupDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup

    @Query private var allTransactions: [FinanceGroupTransaction]
    @Query private var allShares: [FinanceGroupShare]
    @Query private var categoryRules: [FinanceGroupCategoryRule]
    @Query private var groupCategories: [FinanceGroupCategory]
    @Query private var attachments: [FinanceGroupAttachment]
    @Query(sort: \TransactionCategory.sortOrder) private var ownCategories: [TransactionCategory]

    @State private var selectedPeriod: FinancePeriod = .currentMonth
    @State private var selectedChart: FinanceGroupChartKind = .contributions
    @State private var selectedCategory: String?
    @State private var selectedBucketDate: Date?
    @State private var chartGestureEnded = true
    @State private var deselectedInGesture: FinanceChartDateSelection?
    @State private var filterState = FinanceFilterState()
    @State private var showingAdvancedFilters = false
    @State private var searchInput = ""
    @State private var isChartCollapsed = false
    @AppStorage(FinanceTransactionSortStorage.key) private var transactionSort: FinanceTransactionSort = .default
    @State private var editing: FinanceGroupTransaction?
    @State private var showingNew = false
    @State private var requestedReceiptSource: ReceiptSourceOption?
    @State private var claiming: FinanceGroupTransaction?
    @State private var showingManagement = false
    @State private var shownReceipts: FinanceGroupReceiptRequest?
    @State private var selectedMember: FinanceGroupMemberSelection?
    // Der Stand beim Oeffnen: er faerbt die neuen Buchungen, solange man hier ist -- der
    // laufende wird beim Hinschauen sofort fortgeschrieben, wie bei den Listen.
    @State private var unreadSince: Date?
    @State private var acknowledgedMentions: Set<UUID> = FinanceMentionAcknowledgements.acknowledged()

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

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
        _groupCategories = Query(filter: #Predicate<FinanceGroupCategory> { $0.groupID == groupID }, sort: \.sortOrder)
        _attachments = Query(filter: #Predicate<FinanceGroupAttachment> { $0.groupID == groupID }, sort: \.createdAt)
    }

    // MARK: - Abgeleitetes

    private var canEdit: Bool { directory.canEdit(group.id) }

    private var emojiByCategory: [String: String] {
        Dictionary(groupCategories.map { ($0.name, $0.emoji) }, uniquingKeysWith: { first, _ in first })
    }

    private var attachmentsByTransaction: [UUID: [FinanceGroupAttachment]] {
        Dictionary(grouping: attachments, by: \.transactionID)
    }

    private var sharesByTransaction: [UUID: [FinanceGroupShare]] {
        Dictionary(grouping: allShares, by: \.transactionID)
    }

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

    // "Max" reicht vom aeltesten Eintrag bis heute -- in den eigenen Finanzen kommt derselbe
    // Anfang aus dem Aggregat-Speicher.
    private var selectedPeriodInterval: DateInterval {
        let interval = selectedPeriod.dateInterval
        guard selectedPeriod == .max, let earliest = allTransactions.map(\.date).min() else { return interval }
        let start = Calendar.current.startOfDay(for: earliest)
        return start < interval.end ? DateInterval(start: start, end: interval.end) : interval
    }

    private var activeInterval: DateInterval {
        filterState.customDateInterval ?? selectedPeriodInterval
    }

    private func chartDateSelection(in aggregates: FinanceAggregates) -> FinanceChartDateSelection? {
        guard selectedChart == .timeline, let selectedBucketDate else { return nil }
        return aggregates.bucketSelection(at: selectedBucketDate)
    }

    // Alles ausser dem, was ein Diagramm gerade eingrenzt: so bleiben Ring und Balken stehen,
    // waehrend die Liste darunter der Auswahl folgt.
    private func passesFilter(_ transaction: FinanceGroupTransaction, receipts: [UUID: [FinanceGroupAttachment]]) -> Bool {
        switch filterState.transactionType {
        case .all: break
        case .income: if transaction.kind != .income { return false }
        case .expenses: if transaction.kind != .expense { return false }
        }
        if filterState.requiresReceipt, (receipts[transaction.id] ?? []).isEmpty { return false }
        if filterState.categoryStates[transaction.category] == .excluded { return false }
        let included = filterState.includedCategories
        if !included.isEmpty, !included.contains(transaction.category) { return false }
        let search = filterState.searchText
        if !search.isEmpty,
           !transaction.title.localizedCaseInsensitiveContains(search),
           !transaction.category.localizedCaseInsensitiveContains(search),
           !transaction.notes.localizedCaseInsensitiveContains(search) {
            return false
        }
        return true
    }

    private func passesChartSelection(_ transaction: FinanceGroupTransaction, dateSelection: FinanceChartDateSelection?) -> Bool {
        if let selectedCategory, transaction.category != selectedCategory { return false }
        if let dateSelection, !dateSelection.interval.contains(transaction.date) { return false }
        return true
    }

    // Einmal je Bild gerechnet und durchgereicht -- eine berechnete Property, die im Filter je
    // Buchung erneut liefe, baute das Aggregat hundertfach.
    private func makeAggregates(from chartTransactions: [FinanceGroupTransaction]) -> FinanceAggregates {
        var builder = FinanceAggregateBuilder(days: FinanceDayIndex.days(in: activeInterval))
        for transaction in chartTransactions {
            builder.add(
                amount: transaction.kind == .income ? transaction.amount : -transaction.amount,
                date: transaction.date,
                category: transaction.category,
                kind: .variable
            )
        }
        return builder.finish()
    }

    private func contributions(in chartTransactions: [FinanceGroupTransaction]) -> [FinanceGroupLedger.Contribution] {
        let byID = Dictionary(chartTransactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = allShares.compactMap { share -> FinanceGroupLedger.ShareEntry? in
            guard let transaction = byID[share.transactionID] else { return nil }
            return FinanceGroupLedger.ShareEntry(userID: share.userID, kind: transaction.kind, amount: share.amount, date: transaction.date)
        }
        return FinanceGroupLedger.contributions(entries, in: nil)
    }

    private func categorySlices(from aggregates: FinanceAggregates) -> [CategoryExpenseSlice] {
        let emojis = emojiByCategory
        return aggregates.categoryTotals
            .compactMap { name, totals -> CategoryExpenseSlice? in
                let amount = totals.expenses
                guard amount > 0 else { return nil }
                return CategoryExpenseSlice(category: name, emoji: emojis[name] ?? "💰", amount: amount)
            }
            .sorted { lhs, rhs in
                if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
                return lhs.category.localizedStandardCompare(rhs.category) == .orderedAscending
            }
    }

    private var categoryOrder: [String] {
        groupCategories
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map(\.name)
    }

    private func sorted(_ transactions: [FinanceGroupTransaction]) -> [FinanceGroupTransaction] {
        transactions.sorted { lhs, rhs in
            switch transactionSort {
            case .dateNewest: lhs.date > rhs.date
            case .dateOldest: lhs.date < rhs.date
            case .largestExpense: signed(lhs) < signed(rhs)
            case .largestIncome: signed(lhs) > signed(rhs)
            case .titleAscending: lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            case .titleDescending: lhs.title.localizedStandardCompare(rhs.title) == .orderedDescending
            }
        }
    }

    private func signed(_ transaction: FinanceGroupTransaction) -> Double {
        transaction.kind == .income ? transaction.amount : -transaction.amount
    }

    // MARK: - Body

    var body: some View {
        let shares = sharesByTransaction
        let receipts = attachmentsByTransaction
        let emojis = emojiByCategory
        let interval = activeInterval
        let chartTransactions = allTransactions.filter { interval.contains($0.date) && passesFilter($0, receipts: receipts) }
        let aggregates = makeAggregates(from: chartTransactions)
        let dateSelection = chartDateSelection(in: aggregates)
        let pinned = allTransactions.filter { transaction in
            openAmount(of: transaction, shares: shares) > 0
                && passesFilter(transaction, receipts: receipts)
                && passesChartSelection(transaction, dateSelection: dateSelection)
        }
        let visible = sorted(allTransactions.filter { transaction in
            interval.contains(transaction.date)
                && openAmount(of: transaction, shares: shares) <= 0
                && passesFilter(transaction, receipts: receipts)
                && passesChartSelection(transaction, dateSelection: dateSelection)
        })
        let chips = activeFilterChips

        List {
            if !canEdit {
                Section {
                    SeatReadOnlyBanner(
                        seats: directory.isLockedBySeats(groupID: group.id) ? directory.seats(of: group.id) : nil,
                        fallback: String(localized: "Diese Gruppe wurde dir nur zum Lesen freigegeben.")
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                FinanceGroupHeader(
                    potBalance: potBalance,
                    members: directory.members(of: group.id),
                    onSelectMember: { selectedMember = FinanceGroupMemberSelection(userID: $0) }
                )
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
                FinanceGroupOverviewHeader(
                    selectedPeriod: $selectedPeriod,
                    selectedChart: $selectedChart,
                    selectedCategory: $selectedCategory,
                    selectedBucketDate: chartSelectionBinding($selectedBucketDate) { aggregates.bucketSelection(at: $0) },
                    isCollapsed: $isChartCollapsed,
                    aggregates: aggregates,
                    categorySlices: categorySlices(from: aggregates),
                    categoryOrder: categoryOrder,
                    contributions: contributions(in: chartTransactions),
                    onShowMember: { selectedMember = FinanceGroupMemberSelection(userID: $0) }
                )
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .listRowBackground(Color(uiColor: .systemGroupedBackground))

            if !chips.isEmpty {
                Section {
                    FinanceActiveFilters(chips: chips, accent: theme.primaryAccent, reset: resetFilters)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                }
            }

            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { transaction in
                        row(for: transaction, shares: shares, receipts: receipts, emojis: emojis, isOpen: true)
                    }
                    .onDelete { offsets in
                        guard canEdit else { return }
                        delete(offsets.compactMap { pinned.indices.contains($0) ? pinned[$0] : nil })
                    }
                } header: {
                    HStack {
                        Label("Offen", systemImage: "person.fill.questionmark")
                        Text("\(pinned.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if visible.isEmpty {
                    ContentUnavailableView(
                        selectedCategory == nil ? "Keine Buchungen" : "Keine Buchungen in dieser Kategorie",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Für den gewählten Zeitraum gibt es keine passenden Buchungen.")
                    )
                    .frame(minHeight: 160)
                } else {
                    ForEach(visible) { transaction in
                        row(for: transaction, shares: shares, receipts: receipts, emojis: emojis, isOpen: false)
                    }
                    .onDelete { offsets in
                        guard canEdit else { return }
                        delete(offsets.compactMap { visible.indices.contains($0) ? visible[$0] : nil })
                    }
                }
            } header: {
                FinanceTransactionsHeader(
                    count: visible.count,
                    selectedCategory: selectedCategory,
                    selectedDateLabel: dateSelection?.label,
                    clearCategory: { selectedCategory = nil },
                    clearDate: { selectedBucketDate = nil },
                    sort: $transactionSort
                )
            }
        }
        .listSectionSpacing(16)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdvancedFilters = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .overlay(alignment: .topTrailing) {
                            if filterState.isActive {
                                Circle()
                                    .fill(theme.primaryAccent)
                                    .frame(width: 6, height: 6)
                                    .offset(x: 5, y: -4)
                            }
                        }
                }
                .accessibilityLabel("Filter")
            }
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
        // Der gescannte Bon landet in der Gruppe: die Buchungsmaske beginnt mit dieser Gruppe
        // vorgewaehlt, umschaltbar wie aus einer verknuepften Liste heraus.
        .receiptCapture(requestedSource: $requestedReceiptSource, defaultGroupID: group.id)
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
        .sheet(item: $shownReceipts) { request in
            ReceiptViewer(documents: request.documents)
        }
        .sheet(item: $selectedMember) { selection in
            FinanceGroupMemberSheet(group: group, userID: selection.userID)
        }
        .sheet(isPresented: $showingAdvancedFilters) {
            FinanceAdvancedFilterView(
                filterState: $filterState,
                categories: groupCategories.map { CategoryChoice(name: $0.name, emoji: $0.emoji) },
                tags: [],
                defaultInterval: selectedPeriodInterval
            ) { choice in
                FinanceGroupCategoryEditor(
                    group: group,
                    category: groupCategories.first { $0.name == choice.name },
                    onSaved: { _ in }
                )
            }
        }
        .refreshable {
            await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
            markSeen()
        }
        .task {
            unreadSince = FinanceGroupUnreadStore.lastSeen(groupID: group.id)
            markSeen()
            await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
            markSeen()
        }
        .onDisappear {
            markSeen()
        }
        .task(id: groupCategories.isEmpty) {
            await seedCategoriesIfNeeded()
        }
        .onChange(of: selectedPeriod) { _, _ in
            selectedCategory = nil
            selectedBucketDate = nil
            filterState.customStartDate = nil
            filterState.customEndDate = nil
        }
        .onChange(of: selectedChart) { _, _ in
            selectedBucketDate = nil
        }
        .onChange(of: filterState) { _, _ in
            selectedBucketDate = nil
        }
        // Getippt wird sofort, gefiltert kurz danach: die Liste soll der Eingabe folgen, nicht
        // sie ausbremsen.
        .task(id: searchInput) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let trimmed = searchInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != filterState.searchText else { return }
            filterState.searchText = trimmed
        }
        .onChange(of: filterState.searchText, initial: true) { _, newValue in
            guard newValue != searchInput.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            searchInput = newValue
        }
    }

    private func row(
        for transaction: FinanceGroupTransaction,
        shares: [UUID: [FinanceGroupShare]],
        receipts: [UUID: [FinanceGroupAttachment]],
        emojis: [String: String],
        isOpen: Bool
    ) -> some View {
        FinanceGroupTransactionRow(
            transaction: transaction,
            emoji: emojis[transaction.category],
            shares: shares[transaction.id] ?? [],
            receiptCount: (receipts[transaction.id] ?? []).count,
            openAmount: isOpen ? openAmount(of: transaction, shares: shares) : 0,
            currentUserID: directory.currentUserID,
            isMentionAcknowledged: acknowledgedMentions.contains(transaction.id),
            canClaim: canEdit,
            onClaim: {
                acknowledgeMention(of: transaction)
                claiming = transaction
            },
            onOpenReceipts: { showReceipts(of: transaction, in: receipts) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            acknowledgeMention(of: transaction)
            guard canEdit else { return }
            editing = transaction
        }
        .listRowBackground(isNewSinceLastVisit(transaction) ? AnyView(unreadRowBackground(isOpen: isOpen)) : (isOpen ? AnyView(openRowBackground) : AnyView(Color(uiColor: .secondarySystemGroupedBackground))))
    }

    // Dieselbe Regel wie die Zahl an der Gruppe: Zahl und Faerbung meinen dieselben Buchungen.
    private func isNewSinceLastVisit(_ transaction: FinanceGroupTransaction) -> Bool {
        FinanceGroupUnread.isUnread(
            createdAt: transaction.createdAt,
            createdBy: transaction.createdBy,
            since: unreadSince,
            currentUserID: directory.currentUserID ?? AccountScope.lastUserID
        )
    }

    private func unreadRowBackground(isOpen: Bool) -> some View {
        ZStack(alignment: .leading) {
            Color(uiColor: .secondarySystemGroupedBackground)
            theme.primaryAccent.opacity(0.08)
            if isOpen {
                Rectangle()
                    .fill(theme.primaryAccent)
                    .frame(width: 3)
            }
        }
    }

    private func markSeen() {
        FinanceGroupUnreadStore.markSeen(groupID: group.id)
        UnreadIndicators.shared.refreshFinanceGroups(in: modelContext)
    }

    // Ein Tipp auf die Buchung reicht: die Markierung hat ihren Zweck erfuellt.
    private func acknowledgeMention(of transaction: FinanceGroupTransaction) {
        guard transaction.mentions(directory.currentUserID ?? AccountScope.lastUserID),
              !acknowledgedMentions.contains(transaction.id)
        else { return }
        FinanceMentionAcknowledgements.acknowledge(transaction.id)
        acknowledgedMentions.insert(transaction.id)
        UnreadIndicators.shared.refreshFinanceGroups(in: modelContext)
    }

    // Offene Ausgaben tragen den Akzent als Grund und einen Balken am Rand -- wie nachgetragene
    // Artikel im laufenden Einkauf: etwas, das auf jemanden wartet. Nicht die Ausgabenfarbe: Rot
    // las sich als Fehler.
    private var openRowBackground: some View {
        ZStack(alignment: .leading) {
            theme.primaryAccent.opacity(0.08)
            Rectangle()
                .fill(theme.primaryAccent)
                .frame(width: 3)
        }
    }

    // Dieselbe Leiste wie in der Finanzuebersicht: Suche links, der Knopf rechts.
    private var actionBar: some View {
        HStack(spacing: InputBarStyle.barSpacing) {
            FinanceSearchField(text: $searchInput)
                .inputFieldSurface()

            if ReceiptSourceOption.scanner.isAvailable {
                AccentCircleButton(systemImage: "doc.viewfinder", accent: theme.primaryAccent, isEnabled: canEdit) {
                    requestedReceiptSource = .scanner
                }
                .accessibilityLabel("Bon scannen")
            }

            AccentCircleButton(systemImage: "plus", accent: theme.primaryAccent, isEnabled: canEdit) {
                showingNew = true
            }
            .accessibilityLabel("Buchung hinzufügen")
        }
        .inputBarContainer()
    }

    // MARK: - Filter

    // Was gerade eingegrenzt ist, steht ueber der Liste und laesst sich dort einzeln aufheben --
    // dieselben Chips wie in den eigenen Finanzen.
    private var activeFilterChips: [FinanceFilterChip] {
        var chips: [FinanceFilterChip] = []
        if filterState.usesCustomDateRange {
            chips.append(FinanceFilterChip(id: "range", label: String(localized: "Eigener Zeitraum")) {
                filterState.customStartDate = nil
                filterState.customEndDate = nil
            })
        }
        if filterState.transactionType != .all {
            chips.append(FinanceFilterChip(id: "type", label: filterState.transactionType.title) {
                filterState.transactionType = .all
            })
        }
        if filterState.requiresReceipt {
            chips.append(FinanceFilterChip(id: "receipt", label: String(localized: "Nur mit Beleg")) {
                filterState.requiresReceipt = false
            })
        }
        if !filterState.searchText.isEmpty {
            chips.append(FinanceFilterChip(id: "search", label: String(localized: "Suche: \(filterState.searchText)")) {
                filterState.searchText = ""
            })
        }
        for name in filterState.includedCategories.sorted() {
            chips.append(FinanceFilterChip(id: "include-\(name)", label: name) {
                filterState.categoryStates[name] = nil
            })
        }
        for name in filterState.excludedCategories.sorted() {
            chips.append(FinanceFilterChip(id: "exclude-\(name)", label: String(localized: "Ohne \(name)")) {
                filterState.categoryStates[name] = nil
            })
        }
        return chips
    }

    private func resetFilters() {
        filterState = FinanceFilterState()
    }

    // Dieselbe Logik wie in der Finanzuebersicht: ein Tipp auf den schon gewaehlten Abschnitt
    // hebt die Auswahl auf, und ein langer Druck, der denselben Abschnitt fortlaufend meldet,
    // waehlt ihn nicht sofort wieder.
    private func chartSelectionBinding(
        _ date: Binding<Date?>,
        resolve: @escaping (Date) -> FinanceChartDateSelection?
    ) -> Binding<Date?> {
        Binding(
            get: { date.wrappedValue },
            set: { newValue in
                guard let newValue else {
                    chartGestureEnded = true
                    deselectedInGesture = nil
                    return
                }
                let startsNewGesture = chartGestureEnded
                chartGestureEnded = false
                let incoming = resolve(newValue)
                if startsNewGesture,
                   let current = date.wrappedValue.flatMap(resolve),
                   let incoming,
                   current == incoming {
                    date.wrappedValue = nil
                    deselectedInGesture = incoming
                    return
                }
                if let deselectedInGesture, deselectedInGesture == incoming {
                    return
                }
                deselectedInGesture = nil
                date.wrappedValue = newValue
            }
        )
    }

    // MARK: - Aktionen

    private func showReceipts(of transaction: FinanceGroupTransaction, in receipts: [UUID: [FinanceGroupAttachment]]) {
        let documents = (receipts[transaction.id] ?? []).compactMap { attachment -> ReceiptDocument? in
            guard let data = attachment.data else { return nil }
            return ReceiptDocument(id: attachment.id, fileName: attachment.fileName, typeIdentifier: attachment.typeIdentifier, data: data)
        }
        guard !documents.isEmpty else { return }
        shownReceipts = FinanceGroupReceiptRequest(id: transaction.id, documents: documents)
    }

    private func name(of userID: UUID) -> String {
        if people.isCurrentUser(userID) || userID == directory.currentUserID { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private func delete(_ transactions: [FinanceGroupTransaction]) {
        let shares = sharesByTransaction
        let receipts = attachmentsByTransaction
        for transaction in transactions {
            for share in shares[transaction.id] ?? [] {
                modelContext.delete(share)
            }
            for attachment in receipts[transaction.id] ?? [] {
                modelContext.delete(attachment)
            }
            modelContext.delete(transaction)
        }
        try? modelContext.save()
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }

    // Gruppen aus der Zeit vor den gemeinsamen Kategorien haben keine: der Eigentuemer bringt
    // seine mit -- nach einem Abgleich, damit nicht zwei Geraete dieselben anlegen.
    private func seedCategoriesIfNeeded() async {
        guard groupCategories.isEmpty, directory.isOwner(of: group.id), !ownCategories.isEmpty else { return }
        await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
        // Frisch geholt statt aus dem `@Query`: das weiss vom eben Abgeglichenen noch nichts.
        let groupID = group.id
        let existing = (try? modelContext.fetchCount(FetchDescriptor<FinanceGroupCategory>(predicate: #Predicate { $0.groupID == groupID }))) ?? 0
        guard existing == 0, !Task.isCancelled else { return }
        let used = Set(allTransactions.map(\.category).filter { !$0.isEmpty })
        var names = ownCategories.map { ($0.name, $0.emoji) }
        for name in used.sorted() where !names.contains(where: { $0.0 == name }) {
            names.append((name, "💰"))
        }
        for (index, entry) in names.enumerated() {
            modelContext.insert(FinanceGroupCategory(groupID: group.id, name: entry.0, emoji: entry.1, sortOrder: index))
        }
        try? modelContext.save()
        await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext)
    }
}

// Die Zeitraeume der Mitgliedsseite -- dieselben, die man in den Finanzen erwartet, dazu ein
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

// Die drei Sichten der Uebersicht -- wie der Schalter in der Finanzuebersicht.
nonisolated enum FinanceGroupChartKind: String, CaseIterable, Identifiable, Sendable {
    case contributions
    case categories
    case timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contributions: String(localized: "Beiträge")
        case .categories: String(localized: "Kategorien")
        case .timeline: String(localized: "Zeiträume")
        }
    }

    var systemImage: String {
        switch self {
        case .contributions: "person.2"
        case .categories: "chart.pie"
        case .timeline: "chart.bar"
        }
    }
}

private struct FinanceGroupMemberSelection: Identifiable {
    let userID: UUID
    var id: UUID { userID }
}

private struct FinanceGroupReceiptRequest: Identifiable {
    let id: UUID
    let documents: [ReceiptDocument]
}

// Die Kasse und wer dabei ist. Ein Tipp auf ein Mitglied oeffnet seine Seite -- die letzten
// Anteile und die Zahlen dazu.
private struct FinanceGroupHeader: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let potBalance: Double
    let members: [RemoteFinanceGroupMember]
    let onSelectMember: (UUID) -> Void

    private let people = ShoppingMemberDirectory.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kasse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(potBalance, format: .currency(code: "EUR"))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(potBalance < 0 ? theme.expenseColor : .primary)
            }

            if !members.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(members, id: \.userID) { member in
                            Button {
                                onSelectMember(member.userID)
                            } label: {
                                HStack(spacing: 8) {
                                    ShoppingParticipantAvatar(
                                        displayName: name(of: member.userID),
                                        identityKey: member.userID.uuidString,
                                        colorSlot: people.colorSlot(for: member.userID),
                                        photoData: people.photo(for: member.userID),
                                        diameter: 32
                                    )
                                    Text(name(of: member.userID))
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                }
                                .padding(.leading, 4)
                                .padding(.trailing, 12)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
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

// Die Uebersicht der Gruppe, gebaut wie `FinanceOverviewHeader`: Zeitraum, die drei Kennzahlen,
// Zuklappen, der Dreierschalter und darunter die gewaehlte Sicht. Was hier angetippt wird,
// grenzt die Buchungen darunter ein.
private struct FinanceGroupOverviewHeader: View {
    @Environment(\.appTheme) private var theme: AppTheme

    @Binding var selectedPeriod: FinancePeriod
    @Binding var selectedChart: FinanceGroupChartKind
    @Binding var selectedCategory: String?
    @Binding var selectedBucketDate: Date?
    @Binding var isCollapsed: Bool
    let aggregates: FinanceAggregates
    let categorySlices: [CategoryExpenseSlice]
    let categoryOrder: [String]
    let contributions: [FinanceGroupLedger.Contribution]
    let onShowMember: (UUID) -> Void

    private let people = ShoppingMemberDirectory.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Zeitraum", selection: $selectedPeriod) {
                ForEach(FinancePeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)

            collapseToggle

            if !isCollapsed {
                Picker("Sicht", selection: $selectedChart) {
                    ForEach(FinanceGroupChartKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                chart
            }
        }
    }

    private var collapseToggle: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) {
                isCollapsed.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                Text(isCollapsed ? "Diagramm einblenden" : "Diagramm ausblenden")
                    .font(.caption.weight(.medium))
                Spacer(minLength: 8)
                if isCollapsed {
                    Label(selectedChart.title, systemImage: selectedChart.systemImage)
                        .font(.caption)
                }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var chart: some View {
        switch selectedChart {
        case .contributions:
            contributionsList
        case .categories:
            FinanceCategoryPieChart(
                side: .expenses,
                slices: categorySlices,
                categoryOrder: categoryOrder,
                selectedCategory: $selectedCategory
            )
        case .timeline:
            FinanceMonthlyBalanceChart(
                selectedDate: $selectedBucketDate,
                buckets: aggregates.balanceBuckets,
                granularity: aggregates.balanceGranularity
            )
            .frame(height: 300)
        }
    }

    // Wer was getragen hat. Ein Tipp oeffnet die Seite der Person.
    @ViewBuilder
    private var contributionsList: some View {
        if contributions.isEmpty {
            ContentUnavailableView("Keine Beiträge", systemImage: "person.2", description: Text("In diesem Zeitraum hat niemand etwas getragen."))
                .frame(maxWidth: .infinity, minHeight: 160)
        } else {
            VStack(spacing: 8) {
                ForEach(contributions, id: \.userID) { contribution in
                    Button {
                        onShowMember(contribution.userID)
                    } label: {
                        HStack(spacing: 12) {
                            ShoppingParticipantAvatar(
                                displayName: name(of: contribution.userID),
                                identityKey: contribution.userID.uuidString,
                                colorSlot: people.colorSlot(for: contribution.userID),
                                photoData: people.photo(for: contribution.userID),
                                diameter: 32
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(of: contribution.userID))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(detail(contribution))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(contribution.total, format: .currency(code: "EUR"))
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func detail(_ contribution: FinanceGroupLedger.Contribution) -> String {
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
        if people.isCurrentUser(userID) { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }
}

private struct FinanceGroupTransactionRow: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    let transaction: FinanceGroupTransaction
    let emoji: String?
    let shares: [FinanceGroupShare]
    let receiptCount: Int
    let openAmount: Double
    let currentUserID: UUID?
    var isMentionAcknowledged = false
    let canClaim: Bool
    let onClaim: () -> Void
    let onOpenReceipts: () -> Void

    private let people = ShoppingMemberDirectory.shared

    private var isIncome: Bool { transaction.kind == .income }

    private var ownShare: Double {
        shares.filter { $0.userID == currentUserID }.reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
            if openAmount > 0 {
                openLine
            }
        }
        .padding(.vertical, 4)
    }

    // Was noch niemand traegt, steht als eine Kapsel ueber die ganze Breite unter der Buchung:
    // Betrag und Handlung in einem Satz, nichts, das rechts allein am Rand haengt. Kein
    // `Label` -- das liess in der Kapsel den Text weg und nur das Symbol stehen.
    private var openLine: some View {
        Group {
            if canClaim {
                Button(action: onClaim) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.fill.checkmark")
                            .font(.caption.weight(.semibold))
                        Text("Offen: \(openAmount.formatted(.currency(code: "EUR"))) – Anteil übernehmen")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(theme.primaryAccent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Text("Offen: \(openAmount.formatted(.currency(code: "EUR")))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryAccent)
            }
        }
        .padding(.leading, 52)
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
            // Das Symbol der Kategorie wie in den eigenen Finanzen; ohne Kategorie bleibt die
            // Richtung des Geldes das Zeichen.
            Group {
                if let emoji, !emoji.isEmpty {
                    Text(emoji)
                        .font(.title2)
                } else {
                    Image(systemName: isIncome ? "arrow.down" : "arrow.up")
                        .foregroundStyle(isIncome ? theme.incomeColor : theme.expenseColor)
                }
            }
            .frame(width: 40, height: 40)
            .background(Color.secondary.opacity(0.1), in: Circle())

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
                if !transaction.mentionedUserIDs.isEmpty {
                    mentionLine
                }
            }

            Spacer()

            if receiptCount > 0 {
                Button(action: onOpenReceipts) {
                    HStack(spacing: 2) {
                        Image(systemName: "paperclip")
                            .font(.caption.weight(.semibold))
                        if receiptCount > 1 {
                            Text("\(receiptCount)")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(theme.primaryAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(theme.primaryAccent.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(receiptCount > 1 ? String(localized: "\(receiptCount) Belege ansehen") : String(localized: "Beleg ansehen"))
            }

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
    }

    // Bis zum ersten Tipp auf die Buchung -- danach ist die Markierung eine Angabe wie jede andere.
    private var isMentioned: Bool { transaction.mentions(currentUserID) && !isMentionAcknowledged }

    // Wer markiert ist, steht mit Bild da; ist man es selbst, in der Akzentfarbe -- das ist die
    // Zeile, die einen etwas angeht.
    private var mentionLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "at")
                .font(.caption.weight(.bold))
            HStack(spacing: -4) {
                ForEach(transaction.mentionedUserIDs, id: \.self) { userID in
                    ShoppingParticipantAvatar(
                        displayName: people.isCurrentUser(userID) ? String(localized: "Du") : (people.displayName(for: userID) ?? "?"),
                        identityKey: userID.uuidString,
                        colorSlot: people.colorSlot(for: userID),
                        photoData: people.photo(for: userID),
                        diameter: 18
                    )
                }
            }
            Text(isMentioned ? "Du bist markiert" : "Markiert")
                .font(.caption.weight(isMentioned ? .semibold : .regular))
        }
        .foregroundStyle(isMentioned ? theme.primaryAccent : .secondary)
        .padding(.top, 2)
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
