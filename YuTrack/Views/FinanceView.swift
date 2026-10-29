import SwiftUI
import SwiftData
import Charts
import Combine

enum FinanceQuickAction: String {
    case addTransaction = "add"

    init?(url: URL) {
        guard url.scheme == "yutrack", url.host == "finance" else { return nil }
        self.init(rawValue: url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    // `yutrack://finance/group?id=<uuid>` -- der Weg aus einer Mitteilung in die Gruppe.
    static func groupID(from url: URL) -> UUID? {
        guard url.scheme == "yutrack", url.host == "finance",
              url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "group"
        else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "id" }?.value
            .flatMap(UUID.init(uuidString:))
    }
}

struct FinanceView: View {
    @Binding var requestsAddTransaction: Bool
    var requestedGroupID: Binding<UUID?> = .constant(nil)

    @State private var navigationPath = NavigationPath()

    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var savingsPots: [FinanceSavingsPot]
    @Query(sort: \FinanceInvestment.sortOrder) private var investments: [FinanceInvestment]
    @Query(sort: \FinanceRecurringPlan.createdAt, order: .reverse) private var recurringPlans: [FinanceRecurringPlan]
    @Query private var accountStates: [FinanceAccountState]
    // Angeboten wird im Filter, was schon vergeben ist -- ein Filter auf ein Schlagwort, das
    // keine Buchung traegt, zeigte nie etwas.
    @Query(filter: #Predicate<Transaction> { $0.tagsRaw != "" }) private var taggedTransactions: [Transaction]
    @Query(filter: #Predicate<Transaction> { $0.needsReview }, sort: \Transaction.date, order: .reverse) private var reviewTransactions: [Transaction]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.modelContext) private var modelContext
    
    
    @State private var showingAddSheet = false
    @State private var showingBalanceCorrection = false
    @State private var editingTransaction: Transaction?
    @State private var shownReceipts: ReceiptViewerRequest?
    @State private var selectedPeriod: FinancePeriod = .last30Days
    @State private var selectedChart: FinanceChartKind = .categories
    @State private var selectedSide: FinanceCategorySide?
    @State private var forecastHorizon: FinanceForecastHorizon = .quarter
    @State private var forecastStore = FinanceForecastStore()
    @State private var selectedCategory: String?
    // Das Feld haelt seinen eigenen Text: die Buchungsliste haengt an einer Abfrage, und die
    // wuerde sonst bei jedem Tastendruck neu aufgebaut.
    @State private var searchInput = ""
    @State private var selectedTrendDate: Date?
    @State private var selectedBucketDate: Date?
    @State private var chartGestureEnded = true
    @State private var deselectedInGesture: FinanceChartDateSelection?
    @State private var showingAdvancedFilters = false
    @State private var filterState = FinanceFilterState()
    @State private var aggregateStore = FinanceAggregateStore()
    @State private var dataRevision = 0
    @State private var visibleLimit = FinanceView.pageSize
    @State private var preparingExport: FinanceExportFormat?
    @State private var preparedExport: FinancePreparedExport?
    @State private var exportErrorMessage: String?
    // Ueber `@AppStorage`, damit der Zustand einen Neustart und den Wechsel zwischen den Tabs
    // ueberlebt: wer die Finanzen als Buchungsliste benutzt, will nicht jedes Mal neu zuklappen.
    @AppStorage("financeChartCollapsed") private var isChartCollapsed = false
    @AppStorage(FinanceTransactionSortStorage.key) private var transactionSortRaw = FinanceTransactionSort.default.rawValue
    @State private var requestedReceiptSource: ReceiptSourceOption?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var availableWidth: CGFloat = 0

    private static let pageSize = 60
    // Ab dieser Breite stehen Uebersicht und Buchungen nebeneinander -- iPad-Querformat liegt
    // deutlich darueber, ein schmales Splitview darunter.
    private static let wideLayoutThreshold: CGFloat = 820

    // Layout **und** Titel haengen an derselben Entscheidung: sonst verschwindet der Titel auch
    // dort, wo noch einspaltig gezeichnet wird -- etwa in einem schmalen Splitview.
    private var isWideLayout: Bool {
        horizontalSizeClass == .regular && availableWidth >= Self.wideLayoutThreshold
    }

    private var transactionSort: FinanceTransactionSort {
        FinanceTransactionSort(rawValue: transactionSortRaw) ?? .default
    }

    private var sortBinding: Binding<FinanceTransactionSort> {
        Binding(
            get: { transactionSort },
            set: { newSort in
                transactionSortRaw = newSort.rawValue
                // Beim Wechsel der Sortierung wieder oben anfangen: die nachgeladenen Seiten
                // gehoerten zur alten Reihenfolge.
                visibleLimit = Self.pageSize
            }
        )
    }

    private var selectedPeriodInterval: DateInterval {
        guard selectedPeriod == .max,
              let firstTransactionDate = aggregateStore.earliestTransactionDate
        else {
            return selectedPeriod.dateInterval
        }
        
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: firstTransactionDate)
        let today = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? Date()
        return DateInterval(start: start, end: end)
    }
    
    private var activeInterval: DateInterval {
        filterState.customDateInterval ?? selectedPeriodInterval
    }
    
    private var transactionFilter: FinanceTransactionFilter {
        FinanceTransactionFilter(
            startDate: activeInterval.start,
            endDate: activeInterval.end,
            searchText: filterState.searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            transactionType: filterState.transactionType,
            includedCategories: filterState.includedCategories.sorted(),
            excludedCategories: filterState.excludedCategories.sorted(),
            includedTags: filterState.includedTags.sorted(),
            excludedTags: filterState.excludedTags.sorted(),
            selectedCategory: selectedCategory,
            selectedInterval: chartDateSelection?.interval,
            selectedSide: selectedSide,
            requiresReceipt: filterState.requiresReceipt
        )
    }

    // chartXSelection ist eine Geste, kein Zustand: beim Loslassen meldet sie wieder nil. Genau
    // dieses nil ist hier das Signal für das Ende einer Geste – die Auswahl selbst bleibt stehen.
    // Trifft die *erste* Meldung einer neuen Geste denselben Eintrag, ist das ein zweiter Druck
    // darauf und hebt die Auswahl auf. Innerhalb einer laufenden Geste wird nie umgeschaltet,
    // sonst würde das Ziehen über einen bereits gewählten Balken flackern.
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

                // Ein langer Druck meldet fortlaufend denselben Eintrag. Ohne diese Sperre würde
                // die zweite Meldung sofort neu auswählen, was das Abwählen wirkungslos macht.
                if let deselectedInGesture, deselectedInGesture == incoming {
                    return
                }

                deselectedInGesture = nil
                date.wrappedValue = newValue
            }
        )
    }

    // Auflösung der Diagramm-Auswahl in einen Zeitraum. Bewusst hier und nicht im Diagramm: die
    // Auswahl muss den Filter der Liste ergänzen, ohne in `chartFilter` zurückzufließen.
    private var selectedBalanceBucket: FinanceBalanceBucket? {
        guard let selectedBucketDate else { return nil }
        return aggregates.balanceBuckets.first { $0.start <= selectedBucketDate && selectedBucketDate < $0.end }
    }

    private var chartDateSelection: FinanceChartDateSelection? {
        switch selectedChart {
        case .categories, .forecast:
            return nil
        case .trend:
            return trendDateSelection
        case .monthly:
            return bucketDateSelection
        }
    }

    private var bucketDateSelection: FinanceChartDateSelection? {
        selectedBucketDate.flatMap(aggregates.bucketSelection(at:))
    }

    private var trendDateSelection: FinanceChartDateSelection? {
        selectedTrendDate.flatMap { aggregates.trendSelection(at: $0, periodStart: activeInterval.start) }
    }

    private var chartFilter: FinanceTransactionFilter {
        transactionFilter.withoutChartSelection
    }

    private var aggregates: FinanceAggregates {
        aggregateStore.aggregates
    }

    private var fixedCostsResult: FinanceFixedCostsCalculator.Result {
        let planTemplates = recurringPlans.compactMap {
            $0.fixedCostsTemplate(savingsPots: savingsPots, investments: investments)
        }
        return FinanceFixedCostsCalculator.calculate(
            templates: recurringTransactions.map(\.fixedCostsTemplate) + planTemplates,
            configuration: accountStates.first?.fixedCostsConfiguration ?? .init(),
            bookedOccurrenceKeys: aggregateStore.bookedRecurringOccurrenceKeys
        )
    }

    private var balanceSummary: FinanceAccountBalanceCalculator.Summary {
        FinanceAccountBalanceCalculator.summary(
            balanceOffset: accountStates.first?.balanceOffset ?? 0,
            pots: savingsPots.map {
                FinanceAccountBalanceCalculator.Pot(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    baseAmount: $0.baseAmount,
                    sortOrder: $0.sortOrder
                )
            },
            totalTransactionsSum: aggregateStore.totalTransactionsSum,
            potTransactionSums: aggregateStore.savingsPotTransactionSums,
            potTransferSums: aggregateStore.savingsPotTransferSums,
            fixedCostsReserved: fixedCostsResult.totalReserved,
            investmentNetOutflow: aggregateStore.investmentNetOutflow
        )
    }

    private var investmentSummary: FinanceInvestmentCalculator.Summary {
        FinanceInvestmentCalculator.summary(
            investments: investments.map {
                FinanceInvestmentCalculator.Investment(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    initialInvestedAmount: $0.initialInvestedAmount,
                    sortOrder: $0.sortOrder
                )
            },
            entries: aggregateStore.investmentEntriesByID.values.flatMap { $0 }
        )
    }

    private var activeSavingsPotsCount: Int {
        savingsPots.count + (balanceSummary.fixedCostsBalance > 0 ? 1 : 0)
    }

    private var displayedTotals: FinanceCategoryTotals {
        aggregates.totals(for: selectedCategory)
    }

    // Das Aggregat kennt weder Diagramm-Auswahl noch Seite -- seine Anzahl passt nur, solange
    // beide aus sind.
    private var displayedCount: Int {
        chartDateSelection == nil && selectedSide == nil
            ? displayedTotals.count
            : aggregateStore.matchingTransactionCount
    }

    private var refreshKey: FinanceAggregateRefreshKey {
        FinanceAggregateRefreshKey(filter: chartFilter, revision: dataRevision)
    }

    // Altbestand kann mehrfach sortOrder 0 haben; ohne den Namen als zweites Kriterium waere die
    // Reihenfolge dort undefiniert und die Farben wechselten zwischen App-Starts.
    private var categoryOrder: [String] {
        categories
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map(\.name)
    }

    private var categorySlices: [CategoryExpenseSlice] {
        aggregates.categoryTotals
            .compactMap { categoryName, totals -> CategoryExpenseSlice? in
                let amount = (selectedSide ?? .expenses).amount(in: totals)
                guard amount > 0 else { return nil }
                return CategoryExpenseSlice(
                    category: categoryName,
                    emoji: categories.first(where: { $0.name == categoryName })?.emoji ?? "💰",
                    amount: amount
                )
            }
            .sorted { lhs, rhs in
                if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
                return lhs.category.localizedStandardCompare(rhs.category) == .orderedAscending
            }
    }

    private var availableTags: [String] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for transaction in taggedTransactions {
            for tag in transaction.tags {
                counts[FinanceTagList.comparisonKey(tag), default: (tag, 0)].count += 1
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                lhs.count == rhs.count
                    ? lhs.tag.localizedStandardCompare(rhs.tag) == .orderedAscending
                    : lhs.count > rhs.count
            }
            .map(\.tag)
    }

    private var activeFilterSummary: [String] {
        var summary = [String(localized: "Zeitraum: \(selectedPeriod.title)")]

        if filterState.usesCustomDateRange {
            summary.append(String(localized: "Eigener Zeitraum"))
        }
        if filterState.requiresReceipt {
            summary.append(String(localized: "Nur mit Beleg"))
        }
        if filterState.transactionType != .all {
            summary.append(String(localized: "Typ: \(filterState.transactionType.title)"))
        }
        if let selectedSide {
            summary.append(String(localized: "Diagramm: \(selectedSide.title)"))
        }

        let searchText = filterState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !searchText.isEmpty {
            summary.append(String(localized: "Suche: \(searchText)"))
        }

        let included = filterState.categoryStates
            .filter { $0.value == .included }
            .keys
            .sorted()
        if !included.isEmpty {
            summary.append(String(localized: "Nur Kategorien: \(included.joined(separator: ", "))"))
        }

        let excluded = filterState.categoryStates
            .filter { $0.value == .excluded }
            .keys
            .sorted()
        if !excluded.isEmpty {
            summary.append(String(localized: "Ohne Kategorien: \(excluded.joined(separator: ", "))"))
        }

        let includedTagNames = filterState.includedTags.sorted()
        if !includedTagNames.isEmpty {
            summary.append(String(localized: "Nur Tags: \(includedTagNames.joined(separator: ", "))"))
        }

        let excludedTagNames = filterState.excludedTags.sorted()
        if !excludedTagNames.isEmpty {
            summary.append(String(localized: "Ohne Tags: \(excludedTagNames.joined(separator: ", "))"))
        }

        if let selectedCategory {
            summary.append(String(localized: "Ausgewählte Kategorie: \(selectedCategory)"))
        }

        return summary
    }
    
    // Auf dem iPad im Querformat stehen Diagramme und Buchungen nebeneinander statt untereinander:
    // Hochkant ist die Uebersicht ein langer Streifen, quer bliebe rechts sonst die halbe Flaeche
    // leer. Beide Layouts zeigen dieselben Bausteine, nur anders angeordnet.
    var body: some View {
        NavigationStack(path: $navigationPath) {
            content
            .onChange(of: requestedGroupID.wrappedValue, initial: true) { _, groupID in
                guard let groupID else { return }
                requestedGroupID.wrappedValue = nil
                navigationPath = NavigationPath()
                navigationPath.append(FinanceGroupDestination.group(groupID))
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                availableWidth = newWidth
            }
            .navigationTitle(isWideLayout ? Text(verbatim: "") : Text("Finanzen"))
            .navigationBarTitleDisplayMode(isWideLayout ? .inline : .large)
            .navigationDestination(for: FinanceBudgetDestination.self) { _ in
                FinanceBudgetOverviewView()
            }
            .navigationDestination(for: FinanceSavingsPotDestination.self) { _ in
                FinanceSavingsPotOverviewView()
            }
            .navigationDestination(for: FinanceInvestmentDestination.self) { _ in
                FinanceInvestmentOverviewView()
            }
            .navigationDestination(for: FinanceGroupDestination.self) { destination in
                FinanceGroupDestinationView(destination: destination)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    filterToolbarItem
                }

                ToolbarItem(placement: .topBarTrailing) {
                    exportToolbarItem
                }
            }
            .safeAreaInset(edge: .bottom) { financeActionBar }
            .sheet(isPresented: $showingAddSheet, onDismiss: persistChanges) {
                TransactionComposerView()
            }
            .sheet(isPresented: $showingBalanceCorrection, onDismiss: persistChanges) {
                FinanceBalanceCorrectionSheet(summary: balanceSummary)
            }
            .receiptCapture(requestedSource: $requestedReceiptSource, onCompletion: persistChanges)
            .onChange(of: requestsAddTransaction, initial: true) { _, isRequested in
                guard isRequested else { return }
                requestsAddTransaction = false
                showingAddSheet = true
            }
            .sheet(item: $shownReceipts) { request in
                ReceiptViewer(documents: request.documents)
            }
            .sheet(item: $editingTransaction, onDismiss: persistChanges) { transaction in
                AddTransactionView(transaction: transaction)
            }
            .sheet(item: $preparedExport) { export in
                FinanceShareSheet(url: export.url)
            }
            .alert("Export fehlgeschlagen", isPresented: exportErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportErrorMessage ?? "")
            }
            .sheet(isPresented: $showingAdvancedFilters) {
                FinanceAdvancedFilterView(
                    filterState: $filterState,
                    categories: categories.map { CategoryChoice(name: $0.name, emoji: $0.emoji) },
                    tags: availableTags,
                    defaultInterval: selectedPeriodInterval
                ) { choice in
                    if let category = categories.first(where: { $0.name == choice.name }) {
                        AddTransactionCategoryView(category: category)
                    }
                }
            }
            .task(id: refreshKey) {
                MainThreadCost.measure("Finanz-Aggregate") {
                    aggregateStore.refreshEarliestTransactionDate(revision: dataRevision, context: modelContext)
                    aggregateStore.refreshAccountBalances(revision: dataRevision, context: modelContext)
                    aggregateStore.refresh(
                        filter: chartFilter,
                        interval: activeInterval,
                        revision: dataRevision,
                        context: modelContext
                    )
                }
            }
            .task(id: "\(selectedChart.rawValue)|\(forecastHorizon.rawValue)|\(dataRevision)") {
                guard selectedChart == .forecast else { return }
                forecastStore.refresh(horizon: forecastHorizon, revision: dataRevision, context: modelContext)
            }
            .task(id: FinanceAggregateRefreshKey(filter: transactionFilter, revision: dataRevision)) {
                aggregateStore.refreshMatchingCount(
                    filter: transactionFilter,
                    revision: dataRevision,
                    context: modelContext
                )
            }
            // Nur Speicherungen der Finanzen zaehlen: jede andere -- ein Tastendruck in der
            // Einkaufsliste, ein Gewicht aus Health -- liesse sonst Aggregate, Prognose und
            // Trefferzahl neu rechnen, ohne dass sich eine Buchung geaendert haette.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
                guard ModelSaveChanges(notification).affects(anyOf: YuTrackModelContainer.financeModels) else { return }
                dataRevision += 1
            }
            .onChange(of: transactionFilter) { _, _ in
                visibleLimit = Self.pageSize
            }
            .onAppear {
                seedCategoriesIfNeeded()
                MainThreadCost.measure("Wiederkehrende Buchungen anlegen") {
                    materializeRecurringTransactions()
                }
            }
            .onChange(of: selectedPeriod) { _, _ in
                clearCategoryFilter()
                clearChartDateSelection()
                filterState.customStartDate = nil
                filterState.customEndDate = nil
            }
            .onChange(of: selectedChart) { _, _ in
                clearChartDateSelection()
            }
            .onChange(of: filterState) { _, _ in
                clearChartDateSelection()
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
            // Und zurueck: der Filterdialog traegt dasselbe Feld, beide zeigen denselben Text.
            .onChange(of: filterState.searchText, initial: true) { _, newValue in
                guard newValue != searchInput.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                searchInput = newValue
            }
        }
    }
    
    private func exportRequest(for format: FinanceExportFormat) -> FinanceExportRequest {
        FinanceExportRequest(
            format: format,
            fileName: FinanceExportBuilder.fileName(format: format, interval: activeInterval),
            filter: transactionFilter,
            interval: activeInterval,
            filters: activeFilterSummary,
            palette: FinancePDFPalette(
                accent: theme.primaryAccent,
                income: theme.incomeColor,
                expense: theme.expenseColor
            )
        )
    }

    private func startExport(_ format: FinanceExportFormat) {
        guard preparingExport == nil else { return }
        preparingExport = format
        let request = exportRequest(for: format)

        Task {
            do {
                let url = try await FinanceExportPreparer.prepare(request)
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
                preparedExport = FinancePreparedExport(url: url)
            } catch {
                exportErrorMessage = error.localizedDescription
            }
            preparingExport = nil
        }
    }

    private var exportErrorBinding: Binding<Bool> {
        Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )
    }

    private func deleteTransactions(_ transactions: [Transaction]) {
        for transaction in transactions {
            FinanceTrash.moveToTrash(transaction, in: modelContext)
        }
        persistChanges()
    }

    private func showReceipts(for transaction: Transaction) {
        let documents = transaction.attachments
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap(ReceiptDocument.init)
        guard !documents.isEmpty else { return }

        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        shownReceipts = ReceiptViewerRequest(documents: documents)
    }

    // Nicht gegen die Zahl der **passenden** Buchungen pruefen: laeuft ein Filter neben der
    // Abfrage (Suche, "nur mit Beleg"), ist die viel kleiner als die Zahl der geholten Zeilen --
    // die Liste hoerte dann auf zu laden, obwohl die Treffer erst weiter hinten kommen. Genau
    // deshalb stand bei einer Suche die richtige Anzahl oben und darunter nichts.
    private func showMoreTransactions(fetchedCount: Int) {
        guard fetchedCount >= visibleLimit else { return }
        visibleLimit += Self.pageSize
    }


    // Der Bildschirm besteht aus wenigen grossen Bausteinen; sie liegen einzeln vor, damit der
    // Typechecker den Body noch bewaeltigt (siehe die Notiz zu verschachtelten Bodies in CLAUDE.md).
    @ViewBuilder
    private var content: some View {
        if isWideLayout {
            HStack(spacing: 0) {
                List {
                    overviewSections
                }
                .frame(width: max(availableWidth * 0.42, 360))
                .scrollDismissesKeyboard(.interactively)

                List {
                    activeFilterSection
                    reviewSection
                    transactionSections
                }
                .scrollDismissesKeyboard(.interactively)
            }
        } else {
            List {
                overviewSections
                activeFilterSection
                reviewSection
                transactionSections
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // Eigene Eigenschaft, damit der Body des Bildschirms nicht weiter waechst -- mit der neuen
    // Leiste darin stieg der Typechecker sonst aus.
    @ViewBuilder
    private var exportToolbarItem: some View {
        if let preparingExport {
            ProgressView()
                .accessibilityLabel("\(preparingExport.rawValue)-Export wird vorbereitet")
        } else {
            Menu {
                Section("\(displayedCount) gefilterte Buchungen") {
                    ForEach(FinanceExportFormat.allCases) { format in
                        Button {
                            startExport(format)
                        } label: {
                            Label(format.menuTitle, systemImage: format.systemImageName)
                        }
                    }
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .disabled(displayedCount == 0)
        }
    }


    // Der Trichter ohne Kreis; einen gefuellten gibt es dazu nicht. Dass ein Filter aktiv ist,
    // sagt deshalb ein Punkt daneben -- ueber Farbe ginge es nicht, die Leiste traegt ohnehin
    // schon den Akzent der App.
    private var filterToolbarItem: some View {
        FinanceFilterToolbarButton(isActive: filterState.isActive, accent: theme.primaryAccent) {
            showingAdvancedFilters = true
        }
    }

    // Was gerade eingegrenzt ist, steht ueber der Liste und laesst sich dort einzeln wieder
    // aufheben. Vorher fuehrte der einzige Weg zurueck durch den Filterdialog: oeffnen,
    // zuruecksetzen, anwenden -- drei Schritte, von denen der mittlere nichts sichtbar tat.
    private var activeFilterChips: [FinanceFilterChip] {
        var chips: [FinanceFilterChip] = []

        if filterState.usesCustomDateRange {
            chips.append(FinanceFilterChip(id: "range", label: String(localized: "Eigener Zeitraum")) {
                filterState.customStartDate = nil
                filterState.customEndDate = nil
            })
        }

        if filterState.requiresReceipt {
            chips.append(FinanceFilterChip(id: "receipt", label: String(localized: "Nur mit Beleg")) {
                filterState.requiresReceipt = false
            })
        }

        if filterState.transactionType != .all {
            chips.append(FinanceFilterChip(id: "type", label: filterState.transactionType.title) {
                filterState.transactionType = .all
            })
        }

        let searchText = filterState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !searchText.isEmpty {
            chips.append(FinanceFilterChip(id: "search", label: String(format: String(localized: "Suche: %@"), searchText)) {
                searchInput = ""
                filterState.searchText = ""
            })
        }

        for name in filterState.includedCategories.sorted() {
            chips.append(FinanceFilterChip(id: "in-\(name)", label: String(format: String(localized: "Nur %@"), name)) {
                filterState.categoryStates[name] = nil
            })
        }

        for name in filterState.excludedCategories.sorted() {
            chips.append(FinanceFilterChip(id: "out-\(name)", label: String(format: String(localized: "Ohne %@"), name)) {
                filterState.categoryStates[name] = nil
            })
        }

        for tag in filterState.includedTags.sorted() {
            chips.append(FinanceFilterChip(id: "tag-in-\(tag)", label: String(format: String(localized: "Nur #%@"), tag)) {
                filterState.tagStates[tag] = nil
            })
        }

        for tag in filterState.excludedTags.sorted() {
            chips.append(FinanceFilterChip(id: "tag-out-\(tag)", label: String(format: String(localized: "Ohne #%@"), tag)) {
                filterState.tagStates[tag] = nil
            })
        }

        return chips
    }

    @ViewBuilder
    private var activeFilterSection: some View {
        if !activeFilterChips.isEmpty {
            Section {
                FinanceActiveFilters(chips: activeFilterChips, accent: theme.primaryAccent) {
                    searchInput = ""
                    filterState = FinanceFilterState()
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listSectionSpacing(8)
        }
    }

    // Derselbe Aufbau wie die Leisten im Kalorienteil und im Einkauf: links eine Flaeche, rechts
    // die runden Knoepfe. Statt eines Eingabefeldes traegt die Flaeche hier den Filter -- die
    // zurueckhaltende Nebenaktion, waehrend Bon und Buchung die Akzentfarbe bekommen.
    private var financeActionBar: some View {
        HStack(spacing: InputBarStyle.barSpacing) {
            FinanceSearchField(text: $searchInput)
                .inputFieldSurface()

            if ReceiptSourceOption.scanner.isAvailable {
                AccentCircleButton(systemImage: "doc.viewfinder", accent: theme.primaryAccent) {
                    requestedReceiptSource = .scanner
                }
                .accessibilityLabel("Bon scannen")
            }

            AccentCircleButton(systemImage: "plus", accent: theme.primaryAccent) {
                showingAddSheet = true
            }
            .accessibilityLabel("Buchung hinzufügen")
        }
        .inputBarContainer()
    }

    @ViewBuilder
    private var overviewSections: some View {
        Section {
            FinanceAccountBalanceOverviewRow(
                realBalance: balanceSummary.realBalance,
                actualBalance: balanceSummary.actualBalance,
                potsTotal: balanceSummary.totalPotsBalance,
                potsCount: activeSavingsPotsCount,
                onCorrectBalance: { showingBalanceCorrection = true }
            )
            FinanceSavingsPotLink(
                potsCount: activeSavingsPotsCount,
                potsTotal: balanceSummary.totalPotsBalance
            )
            FinanceInvestmentLink(
                investmentsCount: investments.count,
                totalInvested: investmentSummary.totalNetInvested
            )
            FinanceBudgetLink()
            FinanceGroupLink()
            FinanceGroupPinnedRows()
            FinanceTrashLink()
        }
        // Sonst steht der uebliche Abschnittsabstand zwischen der Zeile und dem Diagramm
        // darunter -- fuer eine einzelne Zeile ist das zu viel Luft.
        .listSectionSpacing(8)

        Section {
            FinanceOverviewHeader(
                selectedPeriod: $selectedPeriod,
                selectedChart: $selectedChart,
                selectedCategory: $selectedCategory,
                selectedTrendDate: chartSelectionBinding($selectedTrendDate) {
                    aggregates.trendSelection(at: $0, periodStart: activeInterval.start)
                },
                selectedBucketDate: chartSelectionBinding($selectedBucketDate) {
                    aggregates.bucketSelection(at: $0)
                },
                aggregates: aggregates,
                forecastHorizon: $forecastHorizon,
                forecastResult: forecastStore.result,
                selectedSide: $selectedSide,
                categorySlices: categorySlices,
                categoryOrder: categoryOrder,
                isCollapsed: $isChartCollapsed,
                canCollapse: !isWideLayout
            )
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        .listRowBackground(Color(uiColor: .systemGroupedBackground))
    }

    // Wie "Offen" in der Gruppe: angepinnt ueber der Liste, unabhaengig vom Zeitraum, mit dem
    // Akzent als Grund und einem Balken am Rand -- etwas, das auf jemanden wartet.
    @ViewBuilder
    private var reviewSection: some View {
        if !reviewTransactions.isEmpty {
            Section {
                ForEach(reviewTransactions) { transaction in
                    Button {
                        editingTransaction = transaction
                    } label: {
                        FinanceTransactionRow(
                            transaction: transaction,
                            categories: categories,
                            savingsPots: savingsPots,
                            onOpenReceipts: { showReceipts(for: transaction) },
                            onConfirmReview: { confirmReview(of: transaction) }
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        ZStack(alignment: .leading) {
                            theme.primaryAccent.opacity(0.08)
                            Rectangle()
                                .fill(theme.primaryAccent)
                                .frame(width: 3)
                        }
                    )
                }
                .onDelete { offsets in
                    deleteTransactions(offsets.compactMap { reviewTransactions.indices.contains($0) ? reviewTransactions[$0] : nil })
                }
            } header: {
                HStack {
                    Label("Zu prüfen", systemImage: "questionmark.circle")
                    Text("\(reviewTransactions.count)")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func confirmReview(of transaction: Transaction) {
        withAnimation {
            transaction.needsReview = false
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        try? modelContext.save()
    }

    @ViewBuilder
    private var transactionSections: some View {
        if aggregateStore.hasLoaded && displayedCount == 0 {
            Section {
                ContentUnavailableView(
                    selectedCategory == nil ? "Keine Buchungen" : "Keine Buchungen in dieser Kategorie",
                    systemImage: "list.bullet.rectangle",
                    description: Text("Für den gewählten Zeitraum gibt es keine passenden Buchungen.")
                )
                .frame(minHeight: 160)
            } header: {
                FinanceTransactionsHeader(
                    count: displayedCount,
                    selectedCategory: selectedCategory,
                    selectedDateLabel: chartDateSelection?.label,
                    clearCategory: clearCategoryFilter,
                    clearDate: clearChartDateSelection,
                    sort: sortBinding
                )
            }
        } else {
            FinanceTransactionRows(
                filter: transactionFilter,
                limit: visibleLimit,
                sort: transactionSort,
                categories: categories,
                savingsPots: savingsPots,
                onSelect: { editingTransaction = $0 },
                onOpenReceipts: showReceipts(for:),
                onDelete: deleteTransactions,
                onReachEnd: showMoreTransactions(fetchedCount:)
            ) { month in
                FinanceTransactionsHeader(
                    month: month,
                    count: displayedCount,
                    selectedCategory: selectedCategory,
                    selectedDateLabel: chartDateSelection?.label,
                    clearCategory: clearCategoryFilter,
                    clearDate: clearChartDateSelection,
                    sort: sortBinding
                )
            }
        }
    }

    private func persistChanges() {
        try? modelContext.save()
        dataRevision += 1
        // Wieder da: der Absturz kam aus der Speicherzuordnung, nicht von hier.
        Task { await FinanceSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }
    
    private func clearCategoryFilter() {
        selectedCategory = nil
    }

    private func clearChartDateSelection() {
        selectedTrendDate = nil
        selectedBucketDate = nil
        chartGestureEnded = true
        deselectedInGesture = nil
    }
    
    private func seedCategoriesIfNeeded() {
        guard categories.isEmpty else { return }
        
        let defaults = [
            TransactionCategory(name: "Lebensmittel", emoji: "🛒", sortOrder: 0),
            TransactionCategory(name: "Miete", emoji: "🏠", sortOrder: 1),
            TransactionCategory(name: "Freizeit", emoji: "🎭", sortOrder: 2),
            TransactionCategory(name: "Gehalt", emoji: "💰", sortOrder: 3),
            TransactionCategory(name: "Transport", emoji: "🚗", sortOrder: 4),
            TransactionCategory(name: "Sonstiges", emoji: "📦", sortOrder: 5)
        ]
        
        for category in defaults {
            modelContext.insert(category)
        }
    }
    
    // Die Erinnerungen werden nur neu geplant, wenn hier wirklich eine Buchung entstanden ist.
    // Beim Start plant `NotificationScheduler` ohnehin alles, und beim Anlegen oder Aendern
    // einer Vorlage plant die jeweilige Maske -- bei jedem Erscheinen dieses Tabs alle Vorlagen
    // durch das Mitteilungszentrum zu schicken waren an die hundert Systemaufrufe fuer nichts.
    private func materializeRecurringTransactions() {
        let descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { $0.recurrenceID != nil })
        RecurringTransactionService().materializeDueTransactions(
            recurringTransactions: recurringTransactions,
            existingTransactions: (try? modelContext.fetch(descriptor)) ?? [],
            in: modelContext
        )
        _ = FinanceRecurringPlanService().materializeDuePlans(in: modelContext)
        guard modelContext.hasChanges else { return }
        persistChanges()
        rescheduleRecurringTransactionReminders()
    }

    private func rescheduleRecurringTransactionReminders() {
        Task {
            let service = RecurringTransactionService()
            for recurringTransaction in recurringTransactions {
                await service.scheduleReminderNotifications(for: recurringTransaction)
            }
        }
    }
}

private struct FinanceOverviewHeader: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Binding var selectedPeriod: FinancePeriod
    @Binding var selectedChart: FinanceChartKind
    @Binding var selectedCategory: String?
    @Binding var selectedTrendDate: Date?
    @Binding var selectedBucketDate: Date?
    
    
    let aggregates: FinanceAggregates
    @Binding var forecastHorizon: FinanceForecastHorizon
    let forecastResult: FinanceForecast.Result
    @Binding var selectedSide: FinanceCategorySide?
    let categorySlices: [CategoryExpenseSlice]
    let categoryOrder: [String]
    @Binding var isCollapsed: Bool
    // Im breiten Layout steht die Uebersicht in einer eigenen Spalte neben den Buchungen --
    // dort verdeckt das Diagramm nichts, und Zuklappen liesse die Spalte bloss leer stehen.
    let canCollapse: Bool

    private var showsChart: Bool {
        !(canCollapse && isCollapsed)
    }


    private var cumulativePoints: [FinanceCumulativePoint] {
        var runningIncome = 0.0
        var runningExpenses = 0.0
        return aggregates.trendPoints.map { point in
            runningIncome += point.income
            runningExpenses += point.expenses
            return FinanceCumulativePoint(date: point.date, income: runningIncome, expenses: runningExpenses)
        }
    }
    
    private func nearestTrendPoint(to date: Date) -> FinanceCumulativePoint? {
        cumulativePoints.min { lhs, rhs in
            abs(lhs.date.timeIntervalSince(date)) < abs(rhs.date.timeIntervalSince(date))
        }
    }
    
    private var selectedTrendPoint: FinanceCumulativePoint? {
        guard selectedChart == .trend, let selectedTrendDate else { return nil }
        return nearestTrendPoint(to: selectedTrendDate)
    }
    
    private var activeTrendPoint: FinanceCumulativePoint? {
        selectedTrendPoint ?? cumulativePoints.last
    }
    
    // Mit gewaehlter Seite schaut man ausdruecklich auf Einnahmen *oder* Ausgaben. Eine im Ring
    // angetippte Kategorie schraenkt dann nur die Buchungen ein: oben stuende sonst 0 € Ausgaben,
    // bloss weil man eine Einnahmenkategorie gewaehlt hat.
    private var totals: FinanceCategoryTotals {
        aggregates.totals(for: selectedSide == nil ? selectedCategory : nil)
    }

    private var displayedIncome: Double {
        selectedTrendPoint?.income ?? totals.income
    }

    private var displayedExpenses: Double {
        selectedTrendPoint?.expenses ?? totals.expenses
    }
    
    private var displayedBalance: Double {
        displayedIncome - displayedExpenses
    }

    private func showsCategories(for side: FinanceCategorySide) -> Bool {
        selectedSide == side
    }

    // Ein Wechsel der Seite waehlt einen anderen Datensatz aus: eine Kategorie, die auf der
    // neuen Seite gar nicht vorkommt, liesse sich sonst nicht mehr abwaehlen.
    private func showCategories(for side: FinanceCategorySide) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        selectedCategory = nil

        guard selectedSide != side else {
            selectedSide = nil
            return
        }

        selectedSide = side
        selectedChart = .categories
        if canCollapse {
            isCollapsed = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Zeitraum", selection: $selectedPeriod) {
                ForEach(FinancePeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            
            HStack(spacing: 12) {
                FinanceMetric(
                    title: "Einnahmen",
                    amount: displayedIncome,
                    color: theme.incomeColor,
                    isShowingCategories: showsCategories(for: .income),
                    action: { showCategories(for: .income) }
                )
                FinanceMetric(
                    title: "Ausgaben",
                    amount: displayedExpenses,
                    color: theme.expenseColor,
                    isShowingCategories: showsCategories(for: .expenses),
                    action: { showCategories(for: .expenses) }
                )
                FinanceMetric(
                    title: "Saldo",
                    amount: displayedBalance,
                    color: displayedBalance >= 0 ? theme.incomeColor : theme.expenseColor
                )
            }

            if canCollapse {
                collapseToggle
            }

            if showsChart {
                Picker("Diagramm", selection: $selectedChart) {
                    ForEach(FinanceChartKind.allCases) { chart in
                        Text(chart.shortTitle).tag(chart)
                    }
                }
                .pickerStyle(.segmented)

                chart
                    .frame(height: selectedChart.hasFixedHeight ? 340 : nil)
            }
        }
    }

    // Zugeklappt wird das Diagramm gar nicht erst gebaut -- Swift Charts rechnet sonst im
    // Verborgenen weiter, und genau davon wollte man ja weg.
    @ViewBuilder
    private var chart: some View {
        Group {
            switch selectedChart {
                case .categories:
                    FinanceCategoryPieChart(
                        side: selectedSide ?? .expenses,
                        slices: categorySlices,
                        categoryOrder: categoryOrder,
                        selectedCategory: $selectedCategory
                    )
                case .trend:
                    FinanceIncomeExpenseLineChart(
                        points: cumulativePoints,
                        activePoint: activeTrendPoint,
                        selectedDate: $selectedTrendDate
                    )
                case .monthly:
                    FinanceMonthlyBalanceChart(
                        selectedDate: $selectedBucketDate,
                        buckets: aggregates.balanceBuckets,
                        granularity: aggregates.balanceGranularity
                    )
                case .forecast:
                    FinanceForecastChart(
                        horizon: $forecastHorizon,
                        result: forecastResult
                    )
            }
        }
    }

    // Der Schalter sagt jetzt selbst, was er tut. Vorher stand hier die Anzahl der Buchungen und
    // war zugleich der Schalter fuers Diagramm: die Zahl steht ohnehin ueber der Buchungsliste,
    // und dass ein Tipp darauf das Diagramm zuklappt, war aus nichts abzulesen. Welches Diagramm
    // wieder erscheint, steht nur im zugeklappten Zustand daneben -- offen sagt das der Picker.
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
}

// Der Filterdialog -- fuer die eigenen Finanzen und fuer die Gruppen derselbe, damit sich beides
// gleich anfuehlt. Kategorien und Schlagworte kommen von aussen, weil sie aus verschiedenen
// Modellen stammen; das Blatt zum Bearbeiten einer Kategorie baut der Aufrufer.
struct FinanceAdvancedFilterView<CategoryEditor: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filterState: FinanceFilterState
    let categories: [CategoryChoice]
    let tags: [String]
    let defaultInterval: DateInterval
    @ViewBuilder let categoryEditor: (CategoryChoice) -> CategoryEditor

    @State private var draft: FinanceFilterState
    @State private var editingCategory: CategoryChoice?

    private var categoryColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 12)]
    }

    private var tagColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 110, maximum: 200), spacing: 8)]
    }

    // Die gewaehlten stehen mit dabei, auch wenn sie an keiner Buchung mehr haengen -- sonst
    // liesse sich ein Filter auf ein geloeschtes Schlagwort hier nicht mehr aufheben.
    private var availableTags: [String] {
        var result = tags
        for tag in draft.tagStates.keys where draft.tagStates[tag] != .neutral && !result.contains(tag) {
            result.append(tag)
        }
        return result
    }

    init(
        filterState: Binding<FinanceFilterState>,
        categories: [CategoryChoice],
        tags: [String],
        defaultInterval: DateInterval,
        @ViewBuilder categoryEditor: @escaping (CategoryChoice) -> CategoryEditor
    ) {
        _filterState = filterState
        self.categories = categories
        self.tags = tags
        self.defaultInterval = defaultInterval
        self.categoryEditor = categoryEditor
        var initialDraft = filterState.wrappedValue
        if !initialDraft.usesCustomDateRange {
            initialDraft.customStartDate = defaultInterval.start
            initialDraft.customEndDate = Calendar.current.date(byAdding: .day, value: -1, to: defaultInterval.end) ?? defaultInterval.start
        }
        _draft = State(initialValue: initialDraft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Zeitraum") {
                    FinanceDatePickerRow(title: "Von", systemImage: "calendar", selection: customStartDate)
                    FinanceDatePickerRow(title: "Bis", systemImage: "calendar.badge.checkmark", selection: customEndDate)
                }
                
                Section("Buchungstyp") {
                    Picker("Buchungstyp", selection: $draft.transactionType) {
                        ForEach(FinanceTransactionTypeFilter.allCases) { type in
                            Label(type.title, systemImage: type.systemImage).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                
                Section("Suche") {
                    TextField("Buchungen suchen", text: $draft.searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    Toggle(isOn: $draft.requiresReceipt) {
                        Label("Nur mit Beleg", systemImage: "paperclip")
                    }
                } footer: {
                    Text("Zeigt nur Buchungen, an denen ein Bon oder eine Rechnung hängt.")
                }
                
                if !availableTags.isEmpty {
                    Section {
                        LazyVGrid(columns: tagColumns, alignment: .leading, spacing: 8) {
                            ForEach(availableTags, id: \.self) { tag in
                                FinanceFilterTagTile(
                                    tag: tag,
                                    state: draft.tagStates[tag, default: .neutral]
                                ) {
                                    draft.cycleTag(tag)
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                    } header: {
                        Text("Tags")
                    } footer: {
                        Text("Einmal tippen zeigt nur diese Buchungen, nochmal tippen schließt sie aus.")
                    }
                }

                Section("Kategorien") {
                    LazyVGrid(columns: categoryColumns, alignment: .leading, spacing: 12) {
                        ForEach(categories) { category in
                            FinanceFilterCategoryTile(
                                category: category,
                                state: draft.categoryStates[category.name, default: .neutral],
                                onLongPress: {
                                    editingCategory = category
                                }
                            ) {
                                draft.cycleCategory(category.name)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                
                ToolbarItem(placement: .bottomBar) {
                    Button("Zurücksetzen") {
                        draft = FinanceFilterState(
                            customStartDate: defaultInterval.start,
                            customEndDate: Calendar.current.date(byAdding: .day, value: -1, to: defaultInterval.end) ?? defaultInterval.start
                        )
                    }
                    .disabled(!draft.isActive)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anwenden") {
                        filterState = draft.normalized(defaultInterval: defaultInterval)
                        dismiss()
                    }
                }
            }
            .sheet(item: $editingCategory) { category in
                categoryEditor(category)
            }
        }
    }
    
    private var customStartDate: Binding<Date> {
        Binding(
            get: { draft.customStartDate ?? defaultInterval.start },
            set: { newValue in
                draft.customStartDate = Calendar.current.startOfDay(for: newValue)
                if let endDate = draft.customEndDate, endDate < newValue {
                    draft.customEndDate = Calendar.current.startOfDay(for: newValue)
                }
            }
        )
    }
    
    private var customEndDate: Binding<Date> {
        Binding(
            get: { draft.customEndDate ?? Calendar.current.date(byAdding: .day, value: -1, to: defaultInterval.end) ?? defaultInterval.start },
            set: { newValue in
                draft.customEndDate = Calendar.current.startOfDay(for: newValue)
                if let startDate = draft.customStartDate, startDate > newValue {
                    draft.customStartDate = Calendar.current.startOfDay(for: newValue)
                }
            }
        )
    }
}

// Dieselbe Dreistufigkeit wie bei den Kategorien -- nur ohne Emoji und in der Breite des Wortes:
// ein Schlagwort ist unterschiedlich lang, eine feste Kachel schnitte es ab.
private struct FinanceFilterTagTile: View {
    let tag: String
    let state: FinanceCategoryFilterState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbolName)
                    .font(.caption2.weight(.semibold))

                Text(tag)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(state.backgroundColor, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(state.borderColor, lineWidth: state == .neutral ? 1 : 2)
            }
            .foregroundStyle(state.foregroundColor)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tag)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Tippen zum Umschalten zwischen zeigen, ausschließen und egal")
    }

    private var symbolName: String {
        switch state {
        case .neutral: "number"
        case .included: "checkmark.circle.fill"
        case .excluded: "minus.circle.fill"
        }
    }

    private var accessibilityValue: String {
        switch state {
        case .neutral: String(localized: "Egal")
        case .included: String(localized: "Nur diese")
        case .excluded: String(localized: "Ausgeschlossen")
        }
    }
}

private struct FinanceFilterCategoryTile: View {
    let category: CategoryChoice
    let state: FinanceCategoryFilterState
    let onLongPress: () -> Void
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Text(category.emoji)
                    .font(.title2)
                Text(category.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 92, height: 82)
            .background(state.backgroundColor, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(state.borderColor, lineWidth: state == .neutral ? 1 : 2)
            }
            .foregroundStyle(state.foregroundColor)
        }
        .buttonStyle(.plain)
        .onLongPressGesture(perform: onLongPress)
    }
}

private struct FinanceDatePickerRow: View {
    let title: LocalizedStringResource
    let systemImage: String
    @Binding var selection: Date
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(.primary)
            Spacer()
            DatePicker(selection: $selection, displayedComponents: .date) {
                Text(title)
            }
                .datePickerStyle(.compact)
                .labelsHidden()
        }
        .padding(.vertical, 2)
    }
}

// Die drei wichtigsten Zahlen der Ansicht standen in `.caption` mit reichlich Spielraum nach
// unten -- je nachdem, was das gewaehlte Diagramm an Platz beanspruchte, schrumpften sie
// unterschiedlich stark. Die Groesse steht jetzt fest (dieselbe wie in `FinanceInlineMetric`),
// der Rest an Spielraum faengt nur noch besonders lange Betraege ab, und `fixedSize` haelt die
// Hoehe unabhaengig davon, was daneben oder darunter liegt.
struct FinanceMetric: View {
    let title: LocalizedStringResource
    let amount: Double
    let color: Color
    var isShowingCategories = false
    var action: (() -> Void)?

    var body: some View {
        if let action {
            // `.buttonStyle(.plain)` und die Farben im Label: der Theme-Akzent aus `ContentView`
            // faerbt das Label eines Buttons sonst selbst ein, und von aussen kommt nichts dagegen an.
            Button(action: action) {
                surface
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isShowingCategories ? .isSelected : [])
            .accessibilityHint("Tippen, um die Kategorien zu zeigen")
        } else {
            surface
        }
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(amount, format: .currency(code: "EUR"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if isShowingCategories {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(color.opacity(0.6), lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

// Der Ring nach Kategorie -- fuer die eigenen Finanzen und fuer die Gruppen derselbe. Die
// Reihenfolge der Kategorien kommt von aussen, weil sie dort aus verschiedenen Modellen stammt;
// aus ihr ergibt sich die feste Farbe jeder Kategorie.
struct FinanceCategoryPieChart: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let side: FinanceCategorySide
    let slices: [CategoryExpenseSlice]
    let categoryOrder: [String]
    @Binding var selectedCategory: String?

    @State private var isExpanded = false
    @State private var touchedSliceID: String?

    private static let maxVisibleSlices = 6
    /// Ab dieser Restanzahl lohnt sich das Bündeln überhaupt.
    private static let minCollapsedRemainder = 2

    private var total: Double {
        slices.reduce(0) { $0 + $1.amount }
    }

    private var hiddenSliceCount: Int {
        max(0, slices.count - Self.maxVisibleSlices)
    }

    private var canCollapse: Bool {
        hiddenSliceCount >= Self.minCollapsedRemainder
    }

    // Aufgeklappt zeigt der Ring **alle** Kategorien, auch die kleinen -- sonst stuende unten eine
    // Kachel, zu der es oben kein Segment gibt.
    //
    // Frueher blieb er bewusst unabhaengig von `isExpanded`, weil ein Wechsel des Datensatzes samt
    // Scale-Domain waehrend einer laufenden Chart-Geste abstuerzt. Das haelt jetzt die Kennung des
    // Diagramms ab (`datasetIdentity`): ein geaenderter Datensatz **ersetzt** den Ring, statt ihn
    // umzurechnen. Ohne diese Kennung darf das hier nicht zurueckgebaut werden.
    private var donutSlices: [CategoryExpenseSlice] {
        guard canCollapse, !isExpanded else { return slices }

        let visible = Array(slices.prefix(Self.maxVisibleSlices))
        let remainder = slices.dropFirst(Self.maxVisibleSlices)
        let otherAmount = remainder.reduce(0) { $0 + $1.amount }

        return visible + [
            CategoryExpenseSlice(
                category: CategoryExpenseSlice.otherCategoryID,
                emoji: "🗂️",
                amount: otherAmount
            )
        ]
    }

    // Ring und Kacheln zeigen dasselbe -- zwei Quellen, die auseinanderlaufen koennen, waeren
    // Kacheln ohne Segment und Segmente ohne Kachel.
    private var listSlices: [CategoryExpenseSlice] {
        donutSlices
    }

    private var selectedSlice: CategoryExpenseSlice? {
        guard let selectedCategory else { return nil }
        return slices.first { $0.category == selectedCategory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChartTitle(title: side.chartTitle, subtitle: "\(subtitle)")

            // Wechselt der Datensatz, wird der Ring **ersetzt** statt umgerechnet -- deshalb traegt
            // die Kennung die Domain der Scale. Charts interpoliert sonst zwischen zwei
            // Datensaetzen mit verschiedenen Domains, und dabei stuerzt es ab: sichtbar wurde das
            // beim Zeitraum "Max", der den Datensatz zweimal kurz hintereinander austauscht
            // (`earliestTransactionDate` kommt erst aus einem `.task` nach) -- und mit gewaehlter
            // Kategorie lief das durch die Animation unten auch noch animiert ab.
            // Die Animation bleibt genau dort, wo die Domain gleich bleibt: bei der Auswahl.
            content
                .id(datasetIdentity)
        }
    }

    private var datasetIdentity: String {
        ([String(describing: side)] + donutSlices.map(\.scaleValue)).joined(separator: "\u{1F}")
    }

    @ViewBuilder
    private var content: some View {
        if slices.isEmpty {
            ContentUnavailableView(String(localized: side.emptyTitle), systemImage: "chart.pie")
                .frame(maxWidth: .infinity, minHeight: 260)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                donut
                    .frame(height: 190)

                categoryList
            }
            .animation(.easeInOut(duration: 0.22), value: selectedCategory)
        }
    }

    private var subtitle: String {
        if selectedCategory != nil {
            return String(localized: "Nochmal tippen, um den Filter aufzuheben")
        }
        return canCollapse && !isExpanded
            ? String(localized: "Top \(Self.maxVisibleSlices) – tippe eine Kategorie zum Filtern")
            : String(localized: "Tippe eine Kategorie zum Filtern")
    }

    // MARK: - Donut

    // Ohne Swift Charts: der Ring sind ein paar Kreisboegen, siehe `FinanceDonutGeometry`.
    // Charts brauchte fuer dieselben sieben Sektoren bei jedem Erscheinen des Tabs eine halbe
    // Sekunde auf dem Hauptthread. Ausgewaehlt wird wie vorher: nach dem Winkel unter dem Finger,
    // ein Tipp schaltet um, ein Wischen ueber den Ring wandert mit.
    private var donut: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = Double(side / 2)
            let spans = FinanceDonutGeometry.spans(amounts: donutSlices.map(\.amount))

            ZStack {
                ForEach(Array(donutSlices.enumerated()), id: \.element.id) { index, slice in
                    FinanceDonutSector(
                        center: center,
                        innerRadius: radius * 0.62,
                        outerRadius: radius * (selectedCategory == slice.category ? 1.0 : 0.94),
                        span: spans[index]
                    )
                    .fill(color(for: slice))
                    .opacity(dimmed(slice) ? 0.28 : 1)
                }

                donutCenter
                    .frame(width: side * 0.5)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay {
                ChartScrubRecognizer(
                    onTap: { location in
                        handleTap(on: slice(at: location, center: center, spans: spans))
                    },
                    onScrubBegan: { location in
                        let touched = slice(at: location, center: center, spans: spans)
                        touchedSliceID = touched?.id
                        handleTap(on: touched)
                    },
                    onScrubChanged: { location in
                        guard let touched = slice(at: location, center: center, spans: spans),
                              touchedSliceID != touched.id
                        else { return }
                        touchedSliceID = touched.id
                        moveSelection(to: touched)
                    },
                    onScrubEnded: { touchedSliceID = nil },
                    scrubKey: { location in slice(at: location, center: center, spans: spans)?.id }
                )
            }
        }
    }

    @ViewBuilder
    private var donutCenter: some View {
        if let selectedSlice {
            VStack(spacing: 2) {
                Text(selectedSlice.emoji)
                    .font(.title3)
                Text(selectedSlice.category)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(selectedSlice.amount, format: .currency(code: "EUR"))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(percentText(for: selectedSlice.amount))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        } else {
            VStack(spacing: 2) {
                Text("Gesamt")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(total, format: .currency(code: "EUR"))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("\(slices.count) Kategorien")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .multilineTextAlignment(.center)
        }
    }

    // MARK: - Kategorie-Liste

    // Kacheln statt Zeilen: nebeneinander passen doppelt so viele Kategorien auf den Schirm, und
    // das Kreisdiagramm ist ohnehin schon hoch. Die Aufteilung sagt der Ring, die Kachel sagt
    // Betrag und Anteil -- der Balken je Zeile war dieselbe Aussage ein drittes Mal.
    //
    // Adaptiv statt fester Spaltenzahl: dieselbe Kachel traegt iPhone-Portrait wie iPad-Querformat,
    // ohne dass eine Zahl im Code die Breite raet.
    private var categoryColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 8)]
    }

    private var categoryList: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: categoryColumns, alignment: .leading, spacing: 8) {
                ForEach(listSlices) { slice in
                    categoryTile(slice: slice, color: color(for: slice))
                }
            }

            if canCollapse && isExpanded {
                Button {
                    collapse()
                } label: {
                    Label("Weniger anzeigen", systemImage: "chevron.up")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    private func categoryTile(slice: CategoryExpenseSlice, color: Color) -> some View {
        let isSelected = selectedCategory == slice.category

        return Button {
            handleTap(on: slice)
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    // Der Punkt traegt die Farbe **ungebrochen**. Die Flaeche dahinter muss blass
                    // bleiben, damit der Text darauf lesbar ist -- und genau dadurch liess sich
                    // die Kachel nicht mehr dem Ringsegment zuordnen. Zwei Auftraege, zwei
                    // Elemente.
                    Circle()
                        .fill(color)
                        .frame(width: 9, height: 9)

                    Text(slice.emoji)
                        .font(.footnote)

                    if slice.isOther {
                        Text("\(hiddenSliceCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }

                Text(slice.isOther ? String(localized: "Sonstige") : slice.category)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.primary)

                // Ganze Euro: in einer Kachel von gut 100 Punkten schrumpfen "1.234,56 €" auf eine
                // Groesse, die niemand mehr liest. Auf den Cent genau steht der gewaehlte Betrag
                // in der Mitte des Rings.
                Text(slice.amount, format: .currency(code: "EUR").precision(.fractionLength(0)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text(percentText(for: slice.amount))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            // Die Farbe traegt die Kachel immer, nicht nur ausgewaehlt: sie ist die Verbindung zum
            // Ring darueber. Die Auswahl macht sie kraeftiger, statt sie erst einzufuehren.
            .background(color.opacity(isSelected ? 0.26 : 0.12), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                // Der Rahmen traegt die Farbe voll -- ein zweiter Anhaltspunkt neben dem Punkt.
                // Ausgewaehlt wird er dicker, statt erst zu erscheinen: das kleine x brauchte es
                // dafuer nicht, ein zweiter Druck hebt die Auswahl ohnehin auf.
                RoundedRectangle(cornerRadius: 10)
                    .stroke(color, lineWidth: isSelected ? 2.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(slice.isOther ? String(localized: "Sonstige, \(hiddenSliceCount) weitere Kategorien") : slice.category)
        .accessibilityValue("\(slice.amount.formatted(.currency(code: "EUR"))), \(percentText(for: slice.amount))")
        .accessibilityHint(slice.isOther ? "Tippen zum Aufklappen" : (isSelected ? "Tippen, um Filter aufzuheben" : "Tippen zum Filtern"))
    }

    // MARK: - Interaktion

    // Beim Halten und Ziehen folgt die Auswahl dem Finger, ohne umzuschalten -- sonst blinkte sie
    // im Takt der Bewegung. Umgeschaltet wird nur durch einen Tipp.
    private func moveSelection(to slice: CategoryExpenseSlice) {
        guard !slice.isOther else { return }
        selectedCategory = slice.category
    }

    private func handleTap(on slice: CategoryExpenseSlice?) {
        guard let slice else { return }

        if slice.isOther {
            if isExpanded {
                collapse()
            } else {
                setExpanded(true)
            }
            return
        }

        selectedCategory = selectedCategory == slice.category ? nil : slice.category
    }

    private func collapse() {
        setExpanded(false)
        if let selectedCategory,
           !slices.prefix(Self.maxVisibleSlices).contains(where: { $0.category == selectedCategory }) {
            self.selectedCategory = nil
        }
    }

    // Animiert SwiftUI die Höhenänderung dieser List-Zeile, interpoliert es die Zeileninhalte
    // einzeln: Name und Betrag laufen sichtbar auseinander, ein- und ausgeblendete Kategorien
    // überlagern sich. Der Wechsel muss deshalb in einem Zug passieren.
    private func setExpanded(_ expanded: Bool) {
        var transaction = SwiftUI.Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isExpanded = expanded
        }
    }

    private func dimmed(_ slice: CategoryExpenseSlice) -> Bool {
        guard let selectedCategory else { return false }
        if slice.isOther {
            // "Sonstige" bleibt hell, wenn die gewählte Kategorie darin steckt.
            return slices.prefix(Self.maxVisibleSlices).contains { $0.category == selectedCategory }
        }
        return slice.category != selectedCategory
    }

    private func slice(at location: CGPoint, center: CGPoint, spans: [FinanceDonutGeometry.Span]) -> CategoryExpenseSlice? {
        guard let index = FinanceDonutGeometry.index(at: location, center: center, spans: spans),
              donutSlices.indices.contains(index)
        else { return nil }
        return donutSlices[index]
    }

    private func percentText(for amount: Double) -> String {
        guard total > 0 else { return "0 %" }
        return (amount / total).formatted(.percent.precision(.fractionLength(0...1)))
    }

    // MARK: - Farben

    // Der Slot ersetzt bewusst die Position im aktuellen Datensatz: nach dem Betrag vergeben
    // tauschen zwei Kategorien ihre Farbe, sobald ein Zeitraumwechsel ihre Reihenfolge dreht.
    // **Zwoelf Farben, aber beliebig viele Kategorien.** Bei drei Dutzend Kategorien teilen sich
    // mehrere dieselbe Farbe -- das ist hinnehmbar, solange sie nicht **gleichzeitig** im selben
    // Ring stehen. Genau das passierte aber: welche Kategorien gerade Ausgaben tragen, ist Zufall,
    // und dann standen dreimal Lila und kein einziges Gruen nebeneinander.
    //
    // Die feste Farbe einer Kategorie bleibt deshalb ihr **Wunsch**, und nur wenn zwei sichtbare
    // denselben haben, weicht die zweite auf die naechste freie aus. Aufgeloest wird in
    // alphabetischer Reihenfolge und ausdruecklich **nicht** nach Betrag: sonst tauschten zwei
    // Kategorien ihre Farbe, sobald ein Zeitraumwechsel ihre Reihenfolge dreht. So aendert sich
    // eine Farbe nur, wenn sich die Menge der sichtbaren Kategorien aendert.
    private var colorsByCategory: [String: Color] {
        var used = Set<Int>()
        var result: [String: Color] = [:]

        for slice in slices.sorted(by: { $0.category < $1.category }) {
            let preferred = FinanceCategoryColorSlot.slot(for: slice.category, in: categoryOrder)
                % FinanceCategoryColors.count
            var chosen = preferred

            if used.contains(chosen) {
                for offset in 1..<FinanceCategoryColors.count {
                    let candidate = (preferred + offset) % FinanceCategoryColors.count
                    if !used.contains(candidate) {
                        chosen = candidate
                        break
                    }
                }
            }

            used.insert(chosen)
            result[slice.category] = FinanceCategoryColors.color(forSlot: chosen)
        }
        return result
    }

    private func color(for slice: CategoryExpenseSlice) -> Color {
        guard !slice.isOther else { return Color.secondary.opacity(0.55) }

        // Im Schwarz/Weiss-Theme bleibt nur eine Helligkeitsleiter -- dort ist Farbigkeit
        // ausdruecklich abgewaehlt.
        guard paletteAnchorHue != nil else {
            let slot = FinanceCategoryColorSlot.slot(for: slice.category, in: categoryOrder)
            return Color.primary.opacity(1.0 - Double(slot % 6) * 0.15)
        }

        return colorsByCategory[slice.category] ?? FinanceCategoryColors.color(
            forSlot: FinanceCategoryColorSlot.slot(for: slice.category, in: categoryOrder)
        )
    }

    private var paletteAnchorHue: Double? {
        theme.primaryAccent.categoryPaletteHue
    }

    // **In beiden Erscheinungsbildern dieselbe Helligkeit.** Eine Anhebung fuer den Dunkelmodus
    // schob die Farbtoene vom Scheitel des Farbraums weg, und dort tragen sie weniger Buntheit --
    // Orange wurde auf dunklem Grund dadurch wieder blass. Unterschieden wird stattdessen ueber
    // die Buntheit: auf Schwarz wirken volle Farben grell, gedaempft fuegen sie sich ein.
}

extension Color {
    /// Ankerfarbton der Kategorie-Palette. `nil` bei unbunten Akzentfarben (monochromes Theme),
    /// wo eine Farbkreis-Drehung nichts hergibt. Nicht nur fuer Finanz-Kategorien -- auch
    /// die Teilnehmer-Avatare geteilter Listen nehmen denselben Ankerfarbton.
    var categoryPaletteHue: Double? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0

        let resolved = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }

        return FinanceCategoryPalette.hue(ofRed: Double(red), green: Double(green), blue: Double(blue))
    }
}

private struct FinanceIncomeExpenseLineChart: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.appTheme) private var theme: AppTheme
    let points: [FinanceCumulativePoint]
    let activePoint: FinanceCumulativePoint?
    @Binding var selectedDate: Date?

    var body: some View {
        let cumulativePoints = points
        
        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Einnahmen & Ausgaben",
                subtitle: "\(activePoint?.date.formatted(DateDisplay.styled(.dateTime.day().month(.wide).year(), format: dateDisplayFormat)) ?? String(localized: "Kumuliert im gewählten Zeitraum"))"
            )
            
            if cumulativePoints.allSatisfy({ $0.income == 0 && $0.expenses == 0 }) {
                ContentUnavailableView("Keine Daten", systemImage: "chart.xyaxis.line")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart {
                    ForEach(cumulativePoints) { point in
                        LineMark(
                            x: .value("Tag", point.date),
                            y: .value("Betrag", point.income),
                            series: .value("Typ", FinanceSeriesLabel.income)
                        )
                        .foregroundStyle(theme.incomeColor)
                        .interpolationMethod(.linear)
                        
                        LineMark(
                            x: .value("Tag", point.date),
                            y: .value("Betrag", point.expenses),
                            series: .value("Typ", FinanceSeriesLabel.expenses)
                        )
                        .foregroundStyle(theme.expenseColor)
                        .interpolationMethod(.linear)
                    }
                    
                    if let activePoint {
                        RuleMark(x: .value("Ausgewählter Tag", activePoint.date))
                            .foregroundStyle(.secondary.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        
                        PointMark(
                            x: .value("Tag", activePoint.date),
                            y: .value("Einnahmen", activePoint.income)
                        )
                        .foregroundStyle(theme.incomeColor)
                        .symbolSize(60)
                        
                        PointMark(
                            x: .value("Tag", activePoint.date),
                            y: .value("Ausgaben", activePoint.expenses)
                        )
                        .foregroundStyle(theme.expenseColor)
                        .symbolSize(60)
                    }
                }
                .chartXSelection(value: $selectedDate)
                // Ein Tipp waehlt den Tag, Halten und Ziehen wandert, Ziehen allein scrollt die
                // Liste. Das `nil` danach ist fuer `chartSelectionBinding` das Ende der Geste --
                // die Auswahl selbst bleibt stehen.
                .chartTapOrHoldSelection(
                    tap: { proxy, x in
                        proxy.selectXValue(at: x)
                        selectedDate = nil
                    },
                    scrubBegan: { proxy, x in proxy.selectXValue(at: x) },
                    scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
                    scrubEnded: { _ in selectedDate = nil },
                    scrubKey: { proxy, x in
                        (proxy.value(atX: x) as Date?).map { Calendar.current.startOfDay(for: $0) }
                    }
                )
                .chartLegend(position: .bottom)
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(minHeight: 200)
            }
        }
        .padding(.bottom, 28)
        .onDisappear {
            selectedDate = nil
        }
    }
}

/// Kompakte Kennzahl ohne eigenen Hintergrund – für die Zeile innerhalb einer Chart-Karte.
private struct FinanceInlineMetric: View {
    let title: LocalizedStringResource
    let amount: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(amount, format: .currency(code: "EUR"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Fixkosten & variable Ausgaben

private enum FixedVariableSeriesLabel {
    static let fixed = String(localized: "Fixkosten")
    static let regular = String(localized: "Regelmäßig")
    static let variable = String(localized: "Variabel")
}

// MARK: - Einnahmen & Ausgaben je Periode

struct FinanceMonthlyBalanceChart: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Binding var selectedDate: Date?
    let buckets: [FinanceBalanceBucket]
    let granularity: FinanceBalanceGranularity

    private func selectedBucket(in buckets: [FinanceBalanceBucket]) -> FinanceBalanceBucket? {
        selectedDate.flatMap(bucket(containing:))
    }

    private func bucket(containing date: Date) -> FinanceBalanceBucket? {
        buckets.first { $0.start <= date && date < $0.end }
            ?? buckets.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    var body: some View {
        let selected = selectedBucket(in: buckets)

        // Gesamtsummen stehen bereits in der Kopfzeile darüber, daher hier der Durchschnitt.
        let divisor = Double(max(buckets.count, 1))
        let income = selected?.income ?? buckets.reduce(0) { $0 + $1.income } / divisor
        let expenses = selected?.expenses ?? buckets.reduce(0) { $0 + $1.expenses } / divisor
        let balance = income - expenses
        let isAverage = selected == nil

        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Einnahmen & Ausgaben",
                subtitle: selected.map { "\($0.title)" } ?? "Ø pro \(granularity.unitName) · \(buckets.count) \(buckets.count == 1 ? granularity.unitName : granularity.pluralName)"
            )

            HStack(spacing: 16) {
                FinanceInlineMetric(title: isAverage ? "Ø Einnahmen" : "Einnahmen", amount: income, color: theme.incomeColor)
                FinanceInlineMetric(title: isAverage ? "Ø Ausgaben" : "Ausgaben", amount: expenses, color: theme.expenseColor)
                FinanceInlineMetric(title: isAverage ? "Ø Saldo" : "Saldo", amount: balance, color: balance >= 0 ? theme.incomeColor : theme.expenseColor)
            }

            if buckets.allSatisfy({ $0.income == 0 && $0.expenses == 0 }) {
                ContentUnavailableView("Keine Daten", systemImage: "chart.bar.xaxis")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(buckets) { bucket in
                        BarMark(
                            x: .value("Zeitraum", bucket.start, unit: granularity.calendarComponent),
                            y: .value("Betrag", bucket.income)
                        )
                        .foregroundStyle(by: .value("Typ", FinanceSeriesLabel.income))
                        .position(by: .value("Typ", FinanceSeriesLabel.income))
                        .cornerRadius(3)
                        .opacity(selected == nil || selected?.id == bucket.id ? 1 : 0.35)

                        BarMark(
                            x: .value("Zeitraum", bucket.start, unit: granularity.calendarComponent),
                            y: .value("Betrag", bucket.expenses)
                        )
                        .foregroundStyle(by: .value("Typ", FinanceSeriesLabel.expenses))
                        .position(by: .value("Typ", FinanceSeriesLabel.expenses))
                        .cornerRadius(3)
                        .opacity(selected == nil || selected?.id == bucket.id ? 1 : 0.35)
                    }
                }
                .chartForegroundStyleScale([
                    FinanceSeriesLabel.income: theme.incomeColor,
                    FinanceSeriesLabel.expenses: theme.expenseColor
                ])
                .chartXSelection(value: $selectedDate)
                .chartTapOrHoldSelection(
                    tap: { proxy, x in
                        proxy.selectXValue(at: x)
                        selectedDate = nil
                    },
                    scrubBegan: { proxy, x in proxy.selectXValue(at: x) },
                    scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
                    scrubEnded: { _ in selectedDate = nil },
                    scrubKey: { proxy, x in
                        (proxy.value(atX: x) as Date?).flatMap(bucket(containing:))?.id
                    }
                )
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .chartLegend(position: .bottom, alignment: .center, spacing: 8)
                .frame(maxHeight: .infinity)
            }
        }
    }
}

private enum FinanceSeriesLabel {
    static let income = String(localized: "Einnahmen")
    static let expenses = String(localized: "Ausgaben")
}

struct ChartTitle: View {
    let title: LocalizedStringResource
    let subtitle: LocalizedStringResource
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct FinancePreparedExport: Identifiable {
    let id = UUID()
    let url: URL
}

private struct FinanceShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct FinanceAggregateRefreshKey: Hashable {
    let filter: FinanceTransactionFilter
    let revision: Int
}

// Jeder Monat ist ein eigener Abschnitt, keine Zwischenzeile in einer durchgehenden Liste: die
// Liste soll an der Monatsgrenze sichtbar abreissen, und der Monat steht als Kopf ueber seinem
// Block. Den Kopf der Liste (Anzahl, Filter, Sortierung) traegt der erste Abschnitt mit.
// **Nicht `Equatable` machen und nicht in `.equatable()` wickeln.** Der Versuch, den Body nur bei
// geaenderten Eingaben laufen zu lassen, hat die Liste zerlegt: eine `List` sieht durch
// `EquatableView` hindurch keine Abschnitte und Zeilen mehr, sondern eine einzige Zelle -- alle
// Buchungen standen in einem Block statt als einzelne Zeilen.
private struct FinanceTransactionRows<Header: View>: View {
    @Query private var transactions: [Transaction]
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let filter: FinanceTransactionFilter
    let limit: Int
    let sort: FinanceTransactionSort
    let categories: [TransactionCategory]
    let savingsPots: [FinanceSavingsPot]
    let onSelect: (Transaction) -> Void
    let onOpenReceipts: (Transaction) -> Void
    let onDelete: ([Transaction]) -> Void
    let onReachEnd: (Int) -> Void
    // Bekommt den Monatstitel, sobald die Liste geteilt ist -- sonst nil.
    let header: (String?) -> Header

    init(
        filter: FinanceTransactionFilter,
        limit: Int,
        sort: FinanceTransactionSort,
        categories: [TransactionCategory],
        savingsPots: [FinanceSavingsPot],
        onSelect: @escaping (Transaction) -> Void,
        onOpenReceipts: @escaping (Transaction) -> Void,
        onDelete: @escaping ([Transaction]) -> Void,
        onReachEnd: @escaping (Int) -> Void,
        @ViewBuilder header: @escaping (String?) -> Header
    ) {
        _transactions = Query(filter.descriptor(limit: limit, sort: sort))
        self.filter = filter
        self.limit = limit
        self.sort = sort
        self.categories = categories
        self.savingsPots = savingsPots
        self.onSelect = onSelect
        self.onOpenReceipts = onOpenReceipts
        self.onDelete = onDelete
        self.onReachEnd = onReachEnd
        self.header = header
    }

    // Beleg-Filter und Suche laufen neben der Abfrage, nicht in ihr -- siehe
    // `FinanceTransactionFilter`.
    // Zu pruefende Buchungen stehen angepinnt darueber, wie die offenen in der Gruppe -- hier
    // nicht noch einmal.
    private var visibleTransactions: [Transaction] {
        let settled = transactions.filter { !$0.needsReview }
        guard filter.needsPostFilter else { return settled }
        return settled.filter(filter.includes)
    }

    var body: some View {
        let visible = visibleTransactions
        let groups = FinanceTransactionMonthGrouping.groups(visible) { $0.date }

        // Ein Zeitraum innerhalb eines Monats braucht keine Ueberschrift -- sie stuende dann
        // einmal ganz oben und sagte nichts, was der Zeitraum-Schalter nicht schon sagt.
        if sort.groupsByMonth && groups.count > 1 {
            ForEach(groups) { group in
                Section {
                    rows(in: group.elements, lastVisible: visible.last)
                } header: {
                    monthHeader(for: group, isFirst: group.id == groups.first?.id)
                }
            }
        } else {
            Section {
                rows(in: visible, lastVisible: visible.last)
            } header: {
                header(nil)
                    .modifier(FinancePaginationBackstop(
                        visibleCount: visible.count,
                        fetchedCount: transactions.count,
                        limit: limit,
                        onReachEnd: onReachEnd
                    ))
            }
        }
    }

    // Sortierung und Filterchips traegt nur der erste Abschnitt -- sie gelten fuer alle Monate,
    // und dreimal dasselbe Menue waere dreimal dieselbe Frage. Dasselbe Muster wie bei den
    // Fixkosten-Gruppen.
    @ViewBuilder
    private func monthHeader(for group: FinanceMonthGroup<Transaction>, isFirst: Bool) -> some View {
        let title = group.start.formatted(
            DateDisplay.styled(.dateTime.month(.wide).year(), format: dateDisplayFormat)
        )

        if isFirst {
            header(title)
        } else {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // Geloescht wird ueber die Indizes der jeweiligen Gruppe, nicht der ganzen Abfrage: `onDelete`
    // meldet die Position innerhalb *seines* ForEach.
    @ViewBuilder
    private func rows(in group: [Transaction], lastVisible: Transaction?) -> some View {
        ForEach(group) { transaction in
            Button {
                onSelect(transaction)
            } label: {
                FinanceTransactionRow(
                    transaction: transaction,
                    categories: categories,
                    savingsPots: savingsPots,
                    onOpenReceipts: { onOpenReceipts(transaction) }
                )
            }
            .buttonStyle(.plain)
            .onAppear {
                if transaction.persistentModelID == lastVisible?.persistentModelID {
                    onReachEnd(transactions.count)
                }
            }
        }
        .onDelete { offsets in
            onDelete(offsets.compactMap { group.indices.contains($0) ? group[$0] : nil })
        }
    }
}

// Ein Filter, der neben der Abfrage laeuft, kann eine ganze Seite wegfiltern -- dann traegt keine
// Zeile den Nachlade-Ausloeser, und die Liste stuende leer, obwohl es weitergeht. In diesem Fall
// laedt sie von selbst weiter, bis etwas sichtbar ist oder die Abfrage nichts mehr nachliefert.
private struct FinancePaginationBackstop: ViewModifier {
    let visibleCount: Int
    let fetchedCount: Int
    let limit: Int
    let onReachEnd: (Int) -> Void

    // Die Kennung nennt **beide** Zahlen. Nur die geholte reichte nicht: aendert sich der
    // Suchbegriff, holt die Abfrage womoeglich genauso viele Zeilen wie zuvor, und der Schritt
    // lief nie wieder an -- die Liste blieb leer, obwohl die Treffer weiter hinten lagen.
    func body(content: Content) -> some View {
        content.task(id: "\(fetchedCount)|\(visibleCount)") {
            guard visibleCount == 0, fetchedCount >= limit else { return }
            onReachEnd(fetchedCount)
        }
    }
}

// Ein Menue statt Auf/Ab-Pfeilen: bei vorzeichenbehafteten Betraegen sagen Richtungsnamen das
// Gegenteil dessen, was man erwartet -- die Faelle heissen deshalb nach ihrer Wirkung.
struct FinanceTransactionSortMenu: View {
    @Binding var sort: FinanceTransactionSort

    var body: some View {
        Menu {
            Picker("Sortierung", selection: $sort) {
                ForEach(FinanceTransactionSort.allCases) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sort.title)
            }
            .font(.caption)
            .textCase(nil)
        }
        .accessibilityLabel("Sortierung")
    }
}

struct FinanceTransactionsHeader: View {
    // Ist die Liste nach Monaten geteilt, ist der Monat die Ueberschrift -- sonst stuenden zwei
    // Ueberschriften uebereinander. Die Anzahl entfaellt dann: neben einem Monatsnamen laese man
    // sie als Anzahl dieses Monats, gezaehlt ist aber der ganze Zeitraum.
    var month: String?
    let count: Int
    let selectedCategory: String?
    let selectedDateLabel: String?
    let clearCategory: () -> Void
    let clearDate: () -> Void
    @Binding var sort: FinanceTransactionSort

    var body: some View {
        HStack {
            if let month {
                Text(month)
            } else {
                Text("Buchungen")
                Text("\(count)")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            FinanceTransactionSortMenu(sort: $sort)
            if let selectedDateLabel {
                Button(action: clearDate) {
                    Label(selectedDateLabel, systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
            }
            if let selectedCategory {
                Button(action: clearCategory) {
                    Label(selectedCategory, systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
            }
        }
        .lineLimit(1)
    }
}

// Nicht `private`: die Budget-Detailseite zeigt dieselbe Zeile, damit eine Buchung ueberall
// gleich aussieht.
struct FinanceTransactionRow: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.appTheme) private var theme: AppTheme
    let transaction: Transaction
    let categories: [TransactionCategory]
    var savingsPots: [FinanceSavingsPot] = []
    let onOpenReceipts: () -> Void
    // Gesetzt nur in der angepinnten "Zu prüfen"-Liste: dann steht unter der Buchung die Kapsel,
    // die sie mit einem Tipp bestaetigt -- dasselbe Bild wie "Offen" in der Gruppe.
    var onConfirmReview: (() -> Void)? = nil
    
    
    private var emoji: String {
        categories.first(where: { $0.name == transaction.category })?.emoji ?? "💰"
    }

    private var savingsPot: FinanceSavingsPot? {
        guard let potID = transaction.savingsPotID else { return nil }
        return savingsPots.first { $0.id == potID }
    }

    private var receiptCount: Int {
        transaction.attachments.count
    }

    private var trimmedNotes: String {
        transaction.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
            if transaction.needsReview, let onConfirmReview {
                reviewLine(confirm: onConfirmReview)
            }
        }
    }

    private func reviewLine(confirm: @escaping () -> Void) -> some View {
        Button(action: confirm) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                Text("Zu prüfen: \(transaction.category) – so übernehmen")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(theme.primaryAccent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 52)
    }

    private var content: some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.title2)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.1), in: Circle())
            
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.title)
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(transaction.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let savingsPot {
                        Text(verbatim: "· \(savingsPot.emoji.isEmpty ? "🐷" : savingsPot.emoji) \(savingsPot.name)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.primaryAccent)
                            .lineLimit(1)
                    }
                }

                if !trimmedNotes.isEmpty {
                    Text(trimmedNotes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if !transaction.tags.isEmpty {
                    FinanceTagStrip(tags: transaction.tags)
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
            
            Text(transaction.amount, format: .currency(code: "EUR"))
                .font(.body.weight(.semibold))
                .foregroundStyle(transaction.amount < 0 ? Color.primary : theme.incomeColor)
        }
        .padding(.vertical, 4)
    }
}

// Tags in einer Zeile: klein, gedeckt und in einer Reihe. Sie sollen die Zeile ergaenzen und
// nicht mit dem Titel um Aufmerksamkeit streiten.
struct FinanceTagStrip: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let tags: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tags.prefix(3), id: \.self) { tag in
                Text(tag)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.primaryAccent.opacity(0.14), in: Capsule())
                    .foregroundStyle(theme.primaryAccent)
            }

            if tags.count > 3 {
                Text("+\(tags.count - 3)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

private struct ReceiptViewerRequest: Identifiable {
    let id = UUID()
    let documents: [ReceiptDocument]
}

// Ein Sektor des Rings; der Aussenradius ist animierbar, damit der ausgewaehlte weich waechst.
private struct FinanceDonutSector: Shape {
    let center: CGPoint
    let innerRadius: Double
    var outerRadius: Double
    let span: FinanceDonutGeometry.Span

    var animatableData: Double {
        get { outerRadius }
        set { outerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(FinanceDonutGeometry.sectorPath(
            center: center,
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            span: span,
            cornerRadius: 4,
            angularInset: 1.5
        ))
    }
}

struct CategoryExpenseSlice: Identifiable {
    /// Sentinel für das gebündelte "Sonstige"-Segment – kann nie ein echter Kategoriename sein.
    static let otherCategoryID = "__yutrack_other__"

    let category: String
    let emoji: String
    let amount: Double

    var id: String { category }
    var isOther: Bool { category == Self.otherCategoryID }
    var scaleValue: String { category }
}

private struct FinanceCumulativePoint: Identifiable {
    let date: Date
    let income: Double
    let expenses: Double
    
    var id: Date { date }
}

nonisolated struct FinanceFilterChip: Identifiable {
    let id: String
    let label: String
    let clear: () -> Void
}

// Das Feld in der unteren Leiste. Es traegt denselben Text wie das Suchfeld im Filterdialog --
// beide schreiben in denselben Filter, damit nicht zwei Sucheingaben nebeneinander leben.
struct FinanceSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: InputBarStyle.fieldContentSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("Suchen", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche löschen")
            }
        }
        .frame(height: InputBarStyle.fieldHeight)
    }
}

struct FinanceActiveFilters: View {
    let chips: [FinanceFilterChip]
    let accent: Color
    let reset: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button(action: chip.clear) {
                        HStack(spacing: 4) {
                            Text(chip.label)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.footnote)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(accent)
                        .background(accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if chips.count > 1 {
                    Button("Alle zurücksetzen", action: reset)
                        .font(.footnote)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }
}

// Der Filter-Knopf in der Leiste, mit dem Punkt, der sagt, dass gerade eingegrenzt wird -- ueber
// Farbe ginge es nicht, die Leiste traegt ohnehin schon den Akzent der App. Eigene Finanzen und
// Gruppen benutzen denselben.
struct FinanceFilterToolbarButton: View {
    let isActive: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "line.3.horizontal.decrease")
                .overlay(alignment: .topTrailing) {
                    if isActive {
                        Circle()
                            .fill(accent)
                            .frame(width: 6, height: 6)
                            .offset(x: 5, y: -4)
                    }
                }
        }
        .accessibilityLabel("Filter")
    }
}

struct FinanceFilterState: Equatable {
    var customStartDate: Date?
    var customEndDate: Date?
    var searchText = ""
    var transactionType: FinanceTransactionTypeFilter = .all
    var categoryStates: [String: FinanceCategoryFilterState] = [:]
    var tagStates: [String: FinanceCategoryFilterState] = [:]
    var requiresReceipt = false
    
    var usesCustomDateRange: Bool {
        customStartDate != nil && customEndDate != nil
    }
    
    var customDateInterval: DateInterval? {
        guard let customStartDate, let customEndDate else { return nil }
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: min(customStartDate, customEndDate))
        let endDay = calendar.startOfDay(for: max(customStartDate, customEndDate))
        let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
        return DateInterval(start: startDay, end: end)
    }
    
    var includedCategories: Set<String> {
        Set(categoryStates.compactMap { key, value in value == .included ? key : nil })
    }

    var excludedCategories: Set<String> {
        Set(categoryStates.compactMap { key, value in value == .excluded ? key : nil })
    }

    var includedTags: Set<String> {
        Set(tagStates.compactMap { key, value in value == .included ? key : nil })
    }

    var excludedTags: Set<String> {
        Set(tagStates.compactMap { key, value in value == .excluded ? key : nil })
    }
    
    var isActive: Bool {
        usesCustomDateRange
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || transactionType != .all
            || requiresReceipt
            || categoryStates.values.contains { $0 != .neutral }
            || tagStates.values.contains { $0 != .neutral }
    }
    
    mutating func cycleCategory(_ categoryName: String) {
        let current = categoryStates[categoryName, default: .neutral]
        categoryStates[categoryName] = current.next
    }

    mutating func cycleTag(_ tag: String) {
        let current = tagStates[tag, default: .neutral]
        tagStates[tag] = current.next
    }
    
    func normalized(defaultInterval: DateInterval) -> FinanceFilterState {
        var copy = self
        copy.searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.categoryStates = categoryStates.filter { $0.value != .neutral }
        copy.tagStates = tagStates.filter { $0.value != .neutral }
        
        if let customInterval = copy.customDateInterval,
           Calendar.current.isDate(customInterval.start, inSameDayAs: defaultInterval.start),
           Calendar.current.isDate(customInterval.end, inSameDayAs: defaultInterval.end) {
            copy.customStartDate = nil
            copy.customEndDate = nil
        }
        
        return copy
    }
}

enum FinanceCategoryFilterState: Equatable {
    case neutral
    case included
    case excluded
    
    var next: Self {
        switch self {
        case .neutral: .included
        case .included: .excluded
        case .excluded: .neutral
        }
    }
    
    var borderColor: Color {
        switch self {
        case .neutral: .secondary.opacity(0.35)
        case .included: .green
        case .excluded: .red
        }
    }
    
    var backgroundColor: Color {
        switch self {
        case .neutral: Color(uiColor: .secondarySystemGroupedBackground)
        case .included: .green.opacity(0.12)
        case .excluded: .red.opacity(0.12)
        }
    }
    
    var foregroundColor: Color {
        switch self {
        case .neutral: .primary
        case .included: .green
        case .excluded: .red
        }
    }
}

private enum FinanceChartKind: Int, CaseIterable, Identifiable {
    case categories
    case trend
    case monthly
    case forecast

    var id: Self { self }

    var title: String {
        switch self {
        case .categories: String(localized: "Kategorien")
        case .trend: String(localized: "Verlauf")
        case .monthly: String(localized: "Einnahmen & Ausgaben je Zeitraum")
        case .forecast: String(localized: "Prognose")
        }
    }

    var shortTitle: String {
        switch self {
        case .categories: String(localized: "Kreis")
        case .trend: String(localized: "Verlauf")
        case .monthly: String(localized: "Zeiträume")
        case .forecast: String(localized: "Prognose")
        }
    }

    // Das Kreisdiagramm bringt mit seiner Kategorienliste eine eigene Hoehe mit und wuerde in
    // 340 Punkten gestaucht.
    // Die Prognose bringt wie das Kreisdiagramm ihre eigene Hoehe mit: Zeitraum-Wahl, Diagramm
    // und die Zeile darunter, die sagt, woraus sie sich speist.
    var hasFixedHeight: Bool {
        self != .categories && self != .forecast
    }

    var systemImage: String {
        switch self {
        case .categories: "chart.pie.fill"
        case .trend: "chart.xyaxis.line"
        case .monthly: "chart.bar.xaxis"
        case .forecast: "chart.line.uptrend.xyaxis"
        }
    }
}

enum FinancePeriod: String, CaseIterable, Identifiable {
    case last7Days
    case last30Days
    case currentMonth
    case currentYear
    case max
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .last7Days: String(localized: "7T")
        case .last30Days: String(localized: "30T")
        case .currentMonth: String(localized: "Monat")
        case .currentYear: String(localized: "Jahr")
        case .max: String(localized: "Max")
        }
    }
    
    var dateInterval: DateInterval {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        
        switch self {
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            return DateInterval(start: start, end: end)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            return DateInterval(start: start, end: end)
        case .currentMonth:
            let start = calendar.dateInterval(of: .month, for: now)?.start ?? today
            return DateInterval(start: start, end: end)
        case .currentYear:
            let start = calendar.dateInterval(of: .year, for: now)?.start ?? today
            return DateInterval(start: start, end: end)
        case .max:
            return DateInterval(start: today, end: end)
        }
    }
    
}

nonisolated enum FinanceForecastHorizon: Int, CaseIterable, Identifiable {
    case month
    case quarter
    case year

    var id: Self { self }

    var days: Int {
        switch self {
        case .month: 30
        case .quarter: 90
        case .year: 365
        }
    }

    // Wie dicht die Punkte liegen. Ein Jahr taeglich waeren 365 Punkte fuer eine Kurve, die
    // ohnehin glatt ist -- und 365 Sortierungen mehr als noetig.
    var resolution: Int {
        switch self {
        case .month: 1
        case .quarter: 3
        case .year: 7
        }
    }

    var title: String {
        switch self {
        case .month: String(localized: "1 Monat")
        case .quarter: String(localized: "3 Monate")
        case .year: String(localized: "1 Jahr")
        }
    }
}

// Die Prognose laeuft ueber die gesamte Historie und ueber 800 simulierte Pfade. Sie gehoert
// deshalb nicht in eine berechnete Property, die bei jedem Neuzeichnen laeuft -- dasselbe Muster
// wie `FinanceAggregateStore` und `NutritionTargetsCache`.
@MainActor
@Observable
final class FinanceForecastStore {
    private(set) var result = FinanceForecast.Result(
        points: [], startingBalance: 0, scheduledTotal: 0,
        regularTotal: 0, variableDailyMean: 0, historyDays: 0
    )

    private var loadedKey: String?

    func refresh(horizon: FinanceForecastHorizon, revision: Int, context: ModelContext) {
        let key = "\(horizon.rawValue)|\(revision)"
        guard loadedKey != key else { return }
        loadedKey = key

        let today = Date()
        let todayIndex = FinanceDayIndex.index(for: today, timeZone: .current)
        let windowStart = Calendar.current.date(byAdding: .day, value: -FinanceForecast.lookbackDays, to: today)
            ?? Date.distantPast

        let all = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        let investmentEntries = (try? context.fetch(FetchDescriptor<FinanceInvestmentEntry>())) ?? []
        let investmentNetOutflow = investmentEntries.reduce(0) { $0 + $1.amount }
        let balanceOffset = ((try? context.fetch(FetchDescriptor<FinanceAccountState>())) ?? []).first?.balanceOffset ?? 0
        // Der Startwert ist der **ganze** Bestand, nicht der des gewaehlten Zeitraums: prognostiziert
        // wird der Kontostand, und der kennt keinen Filter.
        let startingBalance = balanceOffset + all.reduce(0) { $0 + $1.amount } - investmentNetOutflow

        let history = all
            .filter { $0.date >= windowStart }
            .map {
                FinanceForecast.Booking(
                    dayIndex: FinanceDayIndex.index(for: $0.date, timeZone: .current),
                    amount: $0.amount,
                    normalizedTitle: FinanceCategoryResolver.normalized($0.title),
                    hasTemplate: $0.recurrenceID != nil
                )
            }

        let horizonEnd = Calendar.current.date(byAdding: .day, value: horizon.days, to: today) ?? today
        let service = RecurringTransactionService()
        let templates = (try? context.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        let scheduledTransactions = templates
            .filter(\.isActive)
            .flatMap { template in
                service.upcomingDates(for: template, after: today, through: horizonEnd).map {
                    FinanceForecast.ScheduledPayment(
                        dayIndex: FinanceDayIndex.index(for: $0, timeZone: .current),
                        amount: template.amount
                    )
                }
            }

        let existingInvestmentIDs = Set(((try? context.fetch(FetchDescriptor<FinanceInvestment>())) ?? []).map(\.id))
        let planService = FinanceRecurringPlanService()
        let plans = (try? context.fetch(FetchDescriptor<FinanceRecurringPlan>())) ?? []
        let scheduledInvestmentPlans = plans
            .filter {
                $0.isActive
                    && $0.targetKind == .investment
                    && $0.amount > 0
                    && existingInvestmentIDs.contains($0.targetID)
            }
            .flatMap { plan in
                planService.upcomingDates(for: plan, after: today, through: horizonEnd).map {
                    FinanceForecast.ScheduledPayment(
                        dayIndex: FinanceDayIndex.index(for: $0, timeZone: .current),
                        amount: -abs(plan.amount)
                    )
                }
            }

        let scheduled = scheduledTransactions + scheduledInvestmentPlans

        result = FinanceForecast.make(
            startingBalance: startingBalance,
            history: history,
            scheduled: scheduled,
            today: todayIndex,
            horizonDays: horizon.days,
            resolution: horizon.resolution
        )
    }
}

// Die Prognose als Band, nicht als Linie: sie beruht auf Wahrscheinlichkeit, und eine einzelne
// Linie behauptet eine Genauigkeit, die es nicht gibt. Die Flaeche zeigt, wo der Saldo mit
// 80 % Wahrscheinlichkeit liegt, die Linie den mittleren Verlauf.
private struct FinanceForecastChart: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateFormat: DateDisplayFormat

    @Binding var horizon: FinanceForecastHorizon
    let result: FinanceForecast.Result

    private var points: [FinanceForecastPoint] {
        result.points.map {
            FinanceForecastPoint(
                date: FinanceDayIndex.date(forIndex: $0.dayIndex, timeZone: .current),
                expected: $0.expected,
                lower: $0.lower,
                upper: $0.upper
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChartTitle(title: "Voraussichtlicher Saldo", subtitle: "\(subtitle)")

            Picker("Zeitraum", selection: $horizon) {
                ForEach(FinanceForecastHorizon.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)

            if points.isEmpty {
                ContentUnavailableView(
                    "Noch zu wenig Verlauf",
                    systemImage: "chart.line.uptrend.xyaxis",
                    description: Text("Für eine Prognose braucht es mindestens vier Wochen Buchungen. Bis dahin wäre jede Zahl geraten.")
                )
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                chart
                    .frame(height: 220)

                summary
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Datum", point.date),
                    yStart: .value("Untere Grenze", point.lower),
                    yEnd: .value("Obere Grenze", point.upper)
                )
                .foregroundStyle(theme.primaryAccent.opacity(0.16))
                .interpolationMethod(.catmullRom)
            }

            ForEach(points) { point in
                LineMark(
                    x: .value("Datum", point.date),
                    y: .value("Saldo", point.expected)
                )
                .foregroundStyle(theme.primaryAccent)
                .interpolationMethod(.catmullRom)
            }

            RuleMark(y: .value("Null", 0))
                .foregroundStyle(.secondary.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(amount, format: .currency(code: "EUR").precision(.fractionLength(0)))
                    }
                }
            }
        }
        .chartXAxis {
            // Nie `AxisValueLabel(format:)`: SwiftUI loest einen FormatStyle in der Locale der
            // Umgebung auf und wirft die im Style gesetzte weg -- die Datumseinstellung waere
            // damit wirkungslos.
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(DateDisplay.styled(.dateTime.day().month(.abbreviated), format: dateFormat)))
                    }
                }
            }
        }
    }

    // Woraus sich die Zahl speist. Ohne diese Zeile ist eine Prognose eine Behauptung.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(rangeText)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()

            Text(compositionText)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var rangeText: String {
        let format = FloatingPointFormatStyle<Double>.Currency(code: "EUR").precision(.fractionLength(0))
        return String(
            format: String(localized: "Erwartet %1$@, wahrscheinlich zwischen %2$@ und %3$@"),
            result.endingExpected.formatted(format),
            result.endingLower.formatted(format),
            result.endingUpper.formatted(format)
        )
    }

    private var compositionText: String {
        let format = FloatingPointFormatStyle<Double>.Currency(code: "EUR").precision(.fractionLength(0))
        return String(
            format: String(localized: "Feste Termine %1$@ · erkannt regelmäßig %2$@ · Ø %3$@ je Tag sonst"),
            result.scheduledTotal.formatted(format),
            result.regularTotal.formatted(format),
            result.variableDailyMean.formatted(format)
        )
    }

    private var subtitle: String {
        String(format: String(localized: "80 %% Wahrscheinlichkeit · aus %lld Tagen Verlauf"), result.historyDays)
    }
}

private struct FinanceForecastPoint: Identifiable {
    let date: Date
    let expected: Double
    let lower: Double
    let upper: Double

    var id: Date { date }
}
