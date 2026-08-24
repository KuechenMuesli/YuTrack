import SwiftUI
import SwiftData
import Charts

struct FinanceView: View {
    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Environment(\.modelContext) private var modelContext
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    @State private var showingAddSheet = false
    @State private var editingTransaction: Transaction?
    @State private var selectedPeriod: FinancePeriod = .last30Days
    @State private var selectedChart: FinanceChartKind = .categories
    @State private var selectedCategory: String?
    @State private var selectedPieValue: Double?
    @State private var showingAdvancedFilters = false
    @State private var filterState = FinanceFilterState()
    
    private var selectedPeriodInterval: DateInterval {
        guard selectedPeriod == .max,
              let firstTransactionDate = transactions.map(\.date).min()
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
    
    private var periodDays: [Date] {
        FinancePeriod.days(in: activeInterval)
    }
    
    private var periodTransactions: [Transaction] {
        transactions.filter { activeInterval.contains($0.date) }
    }
    
    private var filteredPeriodTransactions: [Transaction] {
        let searchText = filterState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return periodTransactions.filter { transaction in
            if !searchText.isEmpty,
               !transaction.title.localizedCaseInsensitiveContains(searchText) {
                return false
            }
            
            if !filterState.transactionType.includes(transaction) {
                return false
            }
            
            switch filterState.categoryStates[transaction.category, default: .neutral] {
            case .included, .neutral:
                break
            case .excluded:
                return false
            }
            
            let includedCategories = filterState.includedCategories
            if !includedCategories.isEmpty && !includedCategories.contains(transaction.category) {
                return false
            }
            
            return true
        }
    }
    
    private var displayedTransactions: [Transaction] {
        guard let selectedCategory else { return filteredPeriodTransactions }
        return filteredPeriodTransactions.filter { $0.category == selectedCategory }
    }
    
    private var expenseSlices: [CategoryExpenseSlice] {
        let grouped = Dictionary(grouping: filteredPeriodTransactions.filter { $0.amount < 0 }, by: \.category)
        return grouped.map { categoryName, transactions in
            CategoryExpenseSlice(
                category: categoryName,
                emoji: categories.first(where: { $0.name == categoryName })?.emoji ?? "💰",
                amount: transactions.reduce(0) { $0 + abs($1.amount) }
            )
        }
        .filter { $0.amount > 0 }
        .sorted { lhs, rhs in
            if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
            return lhs.category.localizedStandardCompare(rhs.category) == .orderedAscending
        }
    }
    
    private var dailyPoints: [FinanceDailyPoint] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredPeriodTransactions) { transaction in
            calendar.startOfDay(for: transaction.date)
        }
        
        return periodDays.map { day in
            let dayTransactions = grouped[day, default: []]
            let income = dayTransactions.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
            let expenses = dayTransactions.filter { $0.amount < 0 }.reduce(0) { $0 + abs($1.amount) }
            return FinanceDailyPoint(date: day, income: income, expenses: expenses)
        }
    }
    
    private var totalIncome: Double {
        displayedTransactions.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
    }
    
    private var totalExpenses: Double {
        displayedTransactions.filter { $0.amount < 0 }.reduce(0) { $0 + abs($1.amount) }
    }
    
    private var balance: Double {
        totalIncome - totalExpenses
    }

    private var exportTransactions: [FinanceExportTransaction] {
        displayedTransactions.map { transaction in
            FinanceExportTransaction(
                title: transaction.title,
                amount: transaction.amount,
                date: transaction.date,
                category: transaction.category
            )
        }
    }

    private var activeFilterSummary: [String] {
        var summary = ["Zeitraum: \(selectedPeriod.title)"]

        if filterState.usesCustomDateRange {
            summary.append("Eigener Zeitraum")
        }
        if filterState.transactionType != .all {
            summary.append("Typ: \(filterState.transactionType.title)")
        }

        let searchText = filterState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !searchText.isEmpty {
            summary.append("Suche: \(searchText)")
        }

        let included = filterState.categoryStates
            .filter { $0.value == .included }
            .keys
            .sorted()
        if !included.isEmpty {
            summary.append("Nur Kategorien: \(included.joined(separator: ", "))")
        }

        let excluded = filterState.categoryStates
            .filter { $0.value == .excluded }
            .keys
            .sorted()
        if !excluded.isEmpty {
            summary.append("Ohne Kategorien: \(excluded.joined(separator: ", "))")
        }

        if let selectedCategory {
            summary.append("Ausgewählte Kategorie: \(selectedCategory)")
        }

        return summary
    }
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    FinanceOverviewHeader(
                        selectedPeriod: $selectedPeriod,
                        selectedChart: $selectedChart,
                        selectedCategory: $selectedCategory,
                        selectedPieValue: $selectedPieValue,
                        periodTransactions: displayedTransactions,
                        expenseSlices: expenseSlices,
                        dailyPoints: dailyPoints,
                        totalIncome: totalIncome,
                        totalExpenses: totalExpenses,
                        balance: balance
                    )
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .listRowBackground(Color(uiColor: .systemGroupedBackground))
                
                Section {
                    if displayedTransactions.isEmpty {
                        ContentUnavailableView(
                            selectedCategory == nil ? "Keine Buchungen" : "Keine Buchungen in dieser Kategorie",
                            systemImage: "list.bullet.rectangle",
                            description: Text("Für den gewählten Zeitraum gibt es keine passenden Buchungen.")
                        )
                        .frame(minHeight: 160)
                    } else {
                        ForEach(displayedTransactions) { transaction in
                            Button {
                                editingTransaction = transaction
                            } label: {
                                FinanceTransactionRow(transaction: transaction, categories: categories)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete(perform: deleteDisplayedTransactions)
                    }
                } header: {
                    FinanceTransactionsHeader(
                        count: displayedTransactions.count,
                        selectedCategory: selectedCategory,
                        clearCategory: clearCategoryFilter
                    )
                }
            }
            .navigationTitle("Finanzen")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section("\(displayedTransactions.count) gefilterte Buchungen") {
                            ShareLink(
                                item: csvDocument,
                                preview: SharePreview(csvDocument.fileName)
                            ) {
                                Label(FinanceExportFormat.csv.menuTitle, systemImage: FinanceExportFormat.csv.systemImageName)
                            }

                            ShareLink(
                                item: jsonDocument,
                                preview: SharePreview(jsonDocument.fileName)
                            ) {
                                Label(FinanceExportFormat.json.menuTitle, systemImage: FinanceExportFormat.json.systemImageName)
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(displayedTransactions.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    Button {
                        showingAdvancedFilters = true
                    } label: {
                        Label("Filtern", systemImage: filterState.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(filterState.isActive ? theme.primaryAccent : .secondary)
                    
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Hinzufügen", systemImage: "plus")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                }
                .controlSize(.regular)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 6)
                .background(.thinMaterial)
            }
            .sheet(isPresented: $showingAddSheet) {
                AddTransactionView()
            }
            .sheet(item: $editingTransaction) { transaction in
                AddTransactionView(transaction: transaction)
            }
            .sheet(isPresented: $showingAdvancedFilters) {
                FinanceAdvancedFilterView(
                    filterState: $filterState,
                    categories: categories,
                    defaultInterval: selectedPeriodInterval
                )
            }
            .onAppear {
                seedCategoriesIfNeeded()
                materializeRecurringTransactions()
                rescheduleRecurringTransactionReminders()
            }
            .onChange(of: selectedPeriod) { _, _ in
                clearCategoryFilter()
                filterState.customStartDate = nil
                filterState.customEndDate = nil
            }
        }
    }
    
    private var csvDocument: FinanceCSVDocument {
        FinanceCSVDocument(
            fileName: FinanceExportBuilder.fileName(format: .csv, interval: activeInterval),
            text: FinanceExportBuilder.csv(exportTransactions)
        )
    }

    private var jsonDocument: FinanceJSONDocument {
        let text = (try? FinanceExportBuilder.json(
            exportTransactions,
            interval: activeInterval,
            filters: activeFilterSummary
        )) ?? ""

        return FinanceJSONDocument(
            fileName: FinanceExportBuilder.fileName(format: .json, interval: activeInterval),
            text: text
        )
    }

    private func deleteDisplayedTransactions(offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(displayedTransactions[index])
        }
    }
    
    private func clearCategoryFilter() {
        selectedCategory = nil
        selectedPieValue = nil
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
    
    private func materializeRecurringTransactions() {
        RecurringTransactionService().materializeDueTransactions(
            recurringTransactions: recurringTransactions,
            existingTransactions: transactions,
            in: modelContext
        )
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
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Binding var selectedPeriod: FinancePeriod
    @Binding var selectedChart: FinanceChartKind
    @Binding var selectedCategory: String?
    @Binding var selectedPieValue: Double?
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    let periodTransactions: [Transaction]
    let expenseSlices: [CategoryExpenseSlice]
    let dailyPoints: [FinanceDailyPoint]
    let totalIncome: Double
    let totalExpenses: Double
    let balance: Double
    
    @State private var selectedTrendDate: Date?
    
    private var cumulativePoints: [FinanceCumulativePoint] {
        var runningIncome = 0.0
        var runningExpenses = 0.0
        return dailyPoints.map { point in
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
    
    private var displayedIncome: Double {
        selectedTrendPoint?.income ?? totalIncome
    }
    
    private var displayedExpenses: Double {
        selectedTrendPoint?.expenses ?? totalExpenses
    }
    
    private var displayedBalance: Double {
        displayedIncome - displayedExpenses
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
                FinanceMetric(title: "Einnahmen", amount: displayedIncome, color: theme.incomeColor)
                FinanceMetric(title: "Ausgaben", amount: displayedExpenses, color: theme.expenseColor)
                FinanceMetric(title: "Saldo", amount: displayedBalance, color: displayedBalance >= 0 ? theme.incomeColor : theme.expenseColor)
            }
            
            Picker("Diagramm", selection: $selectedChart) {
                ForEach(FinanceChartKind.allCases) { chart in
                    Text(chart.shortTitle).tag(chart)
                }
            }
            .pickerStyle(.segmented)
            
            Group {
                switch selectedChart {
                case .categories:
                    FinanceCategoryPieChart(
                        slices: expenseSlices,
                        selectedCategory: $selectedCategory,
                        selectedPieValue: $selectedPieValue
                    )
                case .trend:
                    FinanceIncomeExpenseLineChart(
                        points: dailyPoints,
                        activePoint: activeTrendPoint,
                        selectedDate: $selectedTrendDate
                    )
                case .weekday:
                    FinanceWeekdayChart(points: dailyPoints)
                case .monthly:
                    FinanceMonthlyBalanceChart(points: dailyPoints)
                }
            }
            .frame(height: selectedChart == .categories ? 470 : 340)
            
            HStack {
                Image(systemName: selectedChart.systemImage)
                    .foregroundStyle(.secondary)
                Text(selectedChart.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(periodTransactions.count) Buchungen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: selectedChart) { _, newValue in
            if newValue != .trend {
                selectedTrendDate = nil
            }
        }
        .onChange(of: selectedPeriod) { _, _ in
            selectedTrendDate = nil
        }
    }
}

private struct FinanceAdvancedFilterView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filterState: FinanceFilterState
    let categories: [TransactionCategory]
    let defaultInterval: DateInterval
    
    @State private var draft: FinanceFilterState
    @State private var editingCategory: TransactionCategory?
    
    private var categoryColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 12)]
    }
    
    init(
        filterState: Binding<FinanceFilterState>,
        categories: [TransactionCategory],
        defaultInterval: DateInterval
    ) {
        _filterState = filterState
        self.categories = categories
        self.defaultInterval = defaultInterval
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
                AddTransactionCategoryView(category: category)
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

private struct FinanceFilterCategoryTile: View {
    let category: TransactionCategory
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
    let title: String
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
            DatePicker(title, selection: $selection, displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "de_DE"))
        }
        .padding(.vertical, 2)
    }
}

private struct FinanceMetric: View {
    let title: String
    let amount: Double
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(amount, format: .currency(code: "EUR"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct FinanceCategoryPieChart: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let slices: [CategoryExpenseSlice]
    @Binding var selectedCategory: String?
    @Binding var selectedPieValue: Double?

    @State private var isExpanded = false

    private static let maxVisibleSlices = 6
    /// Ab dieser Restanzahl lohnt sich das Bündeln überhaupt.
    private static let minCollapsedRemainder = 2

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var total: Double {
        slices.reduce(0) { $0 + $1.amount }
    }

    private var hiddenSliceCount: Int {
        max(0, slices.count - Self.maxVisibleSlices)
    }

    private var canCollapse: Bool {
        hiddenSliceCount >= Self.minCollapsedRemainder
    }

    private var displaySlices: [CategoryExpenseSlice] {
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

    private var colors: [Color] {
        palette(for: displaySlices)
    }

    private var selectedSlice: CategoryExpenseSlice? {
        guard let selectedCategory else { return nil }
        return slices.first { $0.category == selectedCategory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChartTitle(title: "Ausgaben nach Kategorie", subtitle: subtitle)

            if slices.isEmpty {
                ContentUnavailableView("Keine Ausgaben", systemImage: "chart.pie")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                donut
                    .frame(height: 190)

                categoryList
            }
        }
        .animation(.easeInOut(duration: 0.22), value: selectedCategory)
        .animation(.easeInOut(duration: 0.22), value: isExpanded)
    }

    private var subtitle: String {
        if selectedCategory != nil {
            return "Nochmal tippen, um den Filter aufzuheben"
        }
        return canCollapse && !isExpanded
            ? "Top \(Self.maxVisibleSlices) – tippe eine Kategorie zum Filtern"
            : "Tippe eine Kategorie zum Filtern"
    }

    // MARK: - Donut

    private var donut: some View {
        Chart(displaySlices) { slice in
            SectorMark(
                angle: .value("Betrag", slice.amount),
                innerRadius: .ratio(0.62),
                outerRadius: selectedCategory == slice.category ? .ratio(1.0) : .ratio(0.94),
                angularInset: 1.5
            )
            .cornerRadius(4)
            .foregroundStyle(by: .value("Kategorie", slice.scaleValue))
            .opacity(dimmed(slice) ? 0.28 : 1)
        }
        .chartForegroundStyleScale(
            domain: displaySlices.map(\.scaleValue),
            range: colors
        )
        .chartAngleSelection(value: $selectedPieValue)
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    let frame = geometry[plotFrame]
                    donutCenter
                        .frame(width: frame.width * 0.5)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .onChange(of: selectedPieValue) { _, newValue in
            guard let newValue else { return }
            let tappedSlice = slice(for: newValue)
            selectedPieValue = nil

            guard let tappedSlice else { return }
            Task { @MainActor in
                handleTap(on: tappedSlice)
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

    private var categoryList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(displaySlices.enumerated()), id: \.element.id) { index, slice in
                    categoryRow(slice: slice, color: colors[safe: index] ?? theme.primaryAccent)
                }

                if canCollapse && isExpanded {
                    Button {
                        collapse()
                    } label: {
                        Label("Weniger anzeigen", systemImage: "chevron.up")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func categoryRow(slice: CategoryExpenseSlice, color: Color) -> some View {
        let isSelected = selectedCategory == slice.category
        let share = total > 0 ? slice.amount / total : 0

        return Button {
            handleTap(on: slice)
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(color)
                        .frame(width: 10, height: 10)

                    Text(slice.emoji)
                        .font(.footnote)

                    Text(slice.isOther ? "Sonstige" : slice.category)
                        .font(.subheadline)
                        .lineLimit(1)
                        .foregroundStyle(.primary)

                    if slice.isOther {
                        Text("\(hiddenSliceCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(slice.amount, format: .currency(code: "EUR"))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(percentText(for: slice.amount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if slice.isOther {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else if isSelected {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.15))
                        Capsule()
                            .fill(color)
                            .frame(width: max(2, geometry.size.width * share))
                    }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? color.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(slice.isOther ? "Sonstige, \(hiddenSliceCount) weitere Kategorien" : slice.category)
        .accessibilityValue("\(slice.amount.formatted(.currency(code: "EUR"))), \(percentText(for: slice.amount))")
        .accessibilityHint(slice.isOther ? "Tippen zum Aufklappen" : (isSelected ? "Tippen, um Filter aufzuheben" : "Tippen zum Filtern"))
    }

    // MARK: - Interaktion

    private func handleTap(on slice: CategoryExpenseSlice?) {
        guard let slice else { return }

        if slice.isOther {
            isExpanded = true
            return
        }

        selectedCategory = selectedCategory == slice.category ? nil : slice.category
    }

    private func collapse() {
        isExpanded = false
        if let selectedCategory,
           !slices.prefix(Self.maxVisibleSlices).contains(where: { $0.category == selectedCategory }) {
            self.selectedCategory = nil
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

    private func slice(for selectedValue: Double) -> CategoryExpenseSlice? {
        var runningTotal = 0.0
        for slice in displaySlices {
            runningTotal += slice.amount
            if selectedValue <= runningTotal {
                return slice
            }
        }
        return displaySlices.last
    }

    private func percentText(for amount: Double) -> String {
        guard total > 0 else { return "0 %" }
        return (amount / total).formatted(.percent.precision(.fractionLength(0...1)))
    }

    // MARK: - Farben

    private func palette(for slices: [CategoryExpenseSlice]) -> [Color] {
        guard !slices.isEmpty else { return [] }

        let baseColors: [Color] = [
            theme.primaryAccent,
            theme.proteinColor,
            theme.carbColor,
            theme.fatColor
        ]

        return slices.enumerated().map { (index, slice) -> Color in
            if slice.isOther { return Color.secondary.opacity(0.55) }

            if theme == .monochrome {
                // Ohne Farbton bleibt nur eine Helligkeitsleiter zur Unterscheidung.
                let step = Double(index % 6)
                return Color.primary.opacity(1.0 - step * 0.15)
            }

            let baseColor = baseColors[index % baseColors.count]
            let cycle = index / baseColors.count
            return baseColor.chartVariant(cycle: cycle)
        }
    }
}

private extension Color {
    /// Hue-Versatz statt reiner Transparenz, damit Wiederholungen der Basispalette unterscheidbar bleiben.
    func chartVariant(cycle: Int) -> Color {
        guard cycle > 0 else { return self }

        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0

        guard UIColor(self).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return opacity(max(0.3, 1.0 - Double(cycle) * 0.25))
        }

        let shiftedHue = (hue + CGFloat(cycle) * 0.06).truncatingRemainder(dividingBy: 1.0)
        let shiftedSaturation = max(0.32, saturation - CGFloat(cycle) * 0.14)
        let shiftedBrightness = min(1.0, brightness + CGFloat(cycle) * 0.08)

        return Color(
            hue: Double(shiftedHue),
            saturation: Double(shiftedSaturation),
            brightness: Double(shiftedBrightness)
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct FinanceIncomeExpenseLineChart: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let points: [FinanceDailyPoint]
    let activePoint: FinanceCumulativePoint?
    @Binding var selectedDate: Date?
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    private var cumulativePoints: [FinanceCumulativePoint] {
        var runningIncome = 0.0
        var runningExpenses = 0.0
        return points.map { point in
            runningIncome += point.income
            runningExpenses += point.expenses
            return FinanceCumulativePoint(date: point.date, income: runningIncome, expenses: runningExpenses)
        }
    }
    
    var body: some View {
        let cumulativePoints = cumulativePoints
        
        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Einnahmen & Ausgaben",
                subtitle: activePoint?.date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "de_DE"))) ?? "Kumuliert im gewählten Zeitraum"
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
                            series: .value("Typ", "Einnahmen")
                        )
                        .foregroundStyle(theme.incomeColor)
                        .interpolationMethod(.linear)
                        
                        LineMark(
                            x: .value("Tag", point.date),
                            y: .value("Betrag", point.expenses),
                            series: .value("Typ", "Ausgaben")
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
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { _ in
                            selectedDate = nil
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
    let title: String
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

// MARK: - Wochentags-Muster

private struct FinanceWeekdayChart: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let points: [FinanceDailyPoint]
    @State private var selectedSymbol: String?

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var stats: [FinanceWeekdayStat] {
        FinanceWeekdayStat.build(from: points)
    }

    private var overallAverage: Double {
        let days = points.count
        guard days > 0 else { return 0 }
        return points.reduce(0) { $0 + $1.expenses } / Double(days)
    }

    private var selectedStat: FinanceWeekdayStat? {
        guard let selectedSymbol else { return nil }
        return stats.first { $0.symbol == selectedSymbol }
    }

    private var peakStat: FinanceWeekdayStat? {
        stats.max { $0.average < $1.average }
    }

    var body: some View {
        let stats = stats
        let selectedStat = selectedStat
        let peakStat = peakStat

        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Ausgaben nach Wochentag",
                subtitle: selectedStat?.subtitle ?? "Ø pro Wochentag im gewählten Zeitraum"
            )

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedStat?.fullName ?? "Teuerster Tag")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(weekdayHeadline(selected: selectedStat, peak: peakStat))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.expenseColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Ø pro Tag")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(overallAverage, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            if stats.allSatisfy({ $0.average == 0 }) {
                ContentUnavailableView("Keine Ausgaben", systemImage: "calendar")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(stats) { stat in
                        BarMark(
                            x: .value("Wochentag", stat.symbol),
                            y: .value("Ø Ausgaben", stat.average)
                        )
                        .foregroundStyle(barColor(for: stat, selected: selectedStat, peak: peakStat))
                        .cornerRadius(4)
                    }

                    if overallAverage > 0 {
                        RuleMark(y: .value("Ø gesamt", overallAverage))
                            .foregroundStyle(.secondary.opacity(0.65))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Ø")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .chartXScale(domain: FinanceWeekdayStat.symbols)
                .chartXSelection(value: $selectedSymbol)
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func weekdayHeadline(selected: FinanceWeekdayStat?, peak: FinanceWeekdayStat?) -> String {
        if let selected {
            return selected.average.formatted(.currency(code: "EUR"))
        }
        guard let peak, peak.average > 0 else { return "–" }
        return "\(peak.fullName) · \(peak.average.formatted(.currency(code: "EUR")))"
    }

    private func barColor(for stat: FinanceWeekdayStat, selected: FinanceWeekdayStat?, peak: FinanceWeekdayStat?) -> Color {
        if let selected {
            return stat.id == selected.id ? theme.expenseColor : theme.expenseColor.opacity(0.3)
        }
        return stat.id == peak?.id ? theme.expenseColor : theme.expenseColor.opacity(0.62)
    }
}

private struct FinanceWeekdayStat: Identifiable {
    static let symbols = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    static let fullNames = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]

    let index: Int
    let total: Double
    let dayCount: Int

    var id: Int { index }
    var symbol: String { Self.symbols[index] }
    var fullName: String { Self.fullNames[index] }
    var average: Double { dayCount > 0 ? total / Double(dayCount) : 0 }

    var subtitle: String {
        "\(fullName) · \(dayCount)× im Zeitraum · gesamt \(total.formatted(.currency(code: "EUR")))"
    }

    static func build(from points: [FinanceDailyPoint]) -> [FinanceWeekdayStat] {
        let calendar = Calendar.current
        var totals = [Double](repeating: 0, count: 7)
        var counts = [Int](repeating: 0, count: 7)

        for point in points {
            // Calendar liefert 1 = Sonntag; hier auf 0 = Montag umrechnen.
            let weekday = calendar.component(.weekday, from: point.date)
            let index = (weekday + 5) % 7
            totals[index] += point.expenses
            counts[index] += 1
        }

        return (0..<7).map { FinanceWeekdayStat(index: $0, total: totals[$0], dayCount: counts[$0]) }
    }
}

// MARK: - Einnahmen & Ausgaben je Periode

private struct FinanceMonthlyBalanceChart: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let points: [FinanceDailyPoint]
    @State private var selectedDate: Date?

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var granularity: FinanceBalanceGranularity {
        FinanceBalanceGranularity.forDayCount(points.count)
    }

    private var buckets: [FinanceBalanceBucket] {
        granularity.buckets(from: points)
    }

    private func selectedBucket(in buckets: [FinanceBalanceBucket]) -> FinanceBalanceBucket? {
        guard let selectedDate else { return nil }
        return buckets.first { $0.start <= selectedDate && selectedDate < $0.end }
            ?? buckets.min { abs($0.start.timeIntervalSince(selectedDate)) < abs($1.start.timeIntervalSince(selectedDate)) }
    }

    var body: some View {
        let buckets = buckets
        let selected = selectedBucket(in: buckets)

        // Gesamtsummen stehen bereits in der Kopfzeile darüber, daher hier der Durchschnitt.
        let divisor = Double(max(buckets.count, 1))
        let income = selected?.income ?? buckets.reduce(0) { $0 + $1.income } / divisor
        let expenses = selected?.expenses ?? buckets.reduce(0) { $0 + $1.expenses } / divisor
        let balance = income - expenses
        let prefix = selected == nil ? "Ø " : ""

        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Einnahmen & Ausgaben",
                subtitle: selected?.title ?? "Ø pro \(granularity.unitName) · \(buckets.count) \(buckets.count == 1 ? granularity.unitName : granularity.pluralName)"
            )

            HStack(spacing: 16) {
                FinanceInlineMetric(title: prefix + "Einnahmen", amount: income, color: theme.incomeColor)
                FinanceInlineMetric(title: prefix + "Ausgaben", amount: expenses, color: theme.expenseColor)
                FinanceInlineMetric(title: prefix + "Saldo", amount: balance, color: balance >= 0 ? theme.incomeColor : theme.expenseColor)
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
                        .foregroundStyle(by: .value("Typ", "Einnahmen"))
                        .position(by: .value("Typ", "Einnahmen"))
                        .cornerRadius(3)
                        .opacity(selected == nil || selected?.id == bucket.id ? 1 : 0.35)

                        BarMark(
                            x: .value("Zeitraum", bucket.start, unit: granularity.calendarComponent),
                            y: .value("Betrag", bucket.expenses)
                        )
                        .foregroundStyle(by: .value("Typ", "Ausgaben"))
                        .position(by: .value("Typ", "Ausgaben"))
                        .cornerRadius(3)
                        .opacity(selected == nil || selected?.id == bucket.id ? 1 : 0.35)
                    }
                }
                .chartForegroundStyleScale([
                    "Einnahmen": theme.incomeColor,
                    "Ausgaben": theme.expenseColor
                ])
                .chartXSelection(value: $selectedDate)
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .chartLegend(position: .bottom, alignment: .center, spacing: 8)
                .frame(maxHeight: .infinity)
            }
        }
    }
}

private struct FinanceBalanceBucket: Identifiable {
    let start: Date
    let end: Date
    let income: Double
    let expenses: Double
    let granularity: FinanceBalanceGranularity

    var id: Date { start }

    var title: String {
        switch granularity {
        case .week:
            let weekOfYear = Calendar.current.component(.weekOfYear, from: start)
            return "KW \(weekOfYear) · ab \(start.formatted(.dateTime.day().month().locale(Locale(identifier: "de_DE"))))"
        case .month:
            return start.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "de_DE")))
        }
    }
}

private enum FinanceBalanceGranularity {
    case week
    case month

    /// Kurze Zeiträume würden als Monatsbalken nur ein bis zwei Säulen ergeben.
    static func forDayCount(_ dayCount: Int) -> Self {
        dayCount > 70 ? .month : .week
    }

    var unitName: String {
        switch self {
        case .week: "Woche"
        case .month: "Monat"
        }
    }

    var pluralName: String {
        switch self {
        case .week: "Wochen"
        case .month: "Monate"
        }
    }

    var calendarComponent: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        }
    }

    func buckets(from points: [FinanceDailyPoint]) -> [FinanceBalanceBucket] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: points) { point in
            start(for: point.date, calendar: calendar)
        }

        return grouped.keys.sorted().map { start in
            let bucketPoints = grouped[start, default: []]
            return FinanceBalanceBucket(
                start: start,
                end: end(for: start, calendar: calendar),
                income: bucketPoints.reduce(0) { $0 + $1.income },
                expenses: bucketPoints.reduce(0) { $0 + $1.expenses },
                granularity: self
            )
        }
    }

    private func start(for date: Date, calendar: Calendar) -> Date {
        switch self {
        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        case .month:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        }
    }

    private func end(for start: Date, calendar: Calendar) -> Date {
        switch self {
        case .week:
            return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: start) ?? start
        }
    }
}

private struct ChartTitle: View {
    let title: String
    let subtitle: String
    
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

private struct FinanceTransactionsHeader: View {
    let count: Int
    let selectedCategory: String?
    let clearCategory: () -> Void
    
    var body: some View {
        HStack {
            Text("Buchungen")
            Text("\(count)")
                .foregroundStyle(.secondary)
            Spacer()
            if let selectedCategory {
                Button(action: clearCategory) {
                    Label(selectedCategory, systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct FinanceTransactionRow: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let transaction: Transaction
    let categories: [TransactionCategory]
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    private var emoji: String {
        categories.first(where: { $0.name == transaction.category })?.emoji ?? "💰"
    }
    
    var body: some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.title2)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.1), in: Circle())
            
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.title)
                    .font(.headline)
                Text(transaction.date, format: .dateTime.day().month().year())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            Text(transaction.amount, format: .currency(code: "EUR"))
                .font(.body.weight(.semibold))
                .foregroundStyle(transaction.amount < 0 ? Color.primary : theme.incomeColor)
        }
        .padding(.vertical, 4)
    }
}

private struct CategoryExpenseSlice: Identifiable {
    /// Sentinel für das gebündelte "Sonstige"-Segment – kann nie ein echter Kategoriename sein.
    static let otherCategoryID = "__yutrack_other__"

    let category: String
    let emoji: String
    let amount: Double

    var id: String { category }
    var isOther: Bool { category == Self.otherCategoryID }
    var scaleValue: String { category }
}

private struct FinanceDailyPoint: Identifiable {
    let date: Date
    let income: Double
    let expenses: Double
    
    var id: Date { date }
    var balance: Double { income - expenses }
}

private struct FinanceCumulativePoint: Identifiable {
    let date: Date
    let income: Double
    let expenses: Double
    
    var id: Date { date }
}

private struct FinanceFilterState: Equatable {
    var customStartDate: Date?
    var customEndDate: Date?
    var searchText = ""
    var transactionType: FinanceTransactionTypeFilter = .all
    var categoryStates: [String: FinanceCategoryFilterState] = [:]
    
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
    
    var isActive: Bool {
        usesCustomDateRange
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || transactionType != .all
            || categoryStates.values.contains { $0 != .neutral }
    }
    
    mutating func cycleCategory(_ categoryName: String) {
        let current = categoryStates[categoryName, default: .neutral]
        categoryStates[categoryName] = current.next
    }
    
    func normalized(defaultInterval: DateInterval) -> FinanceFilterState {
        var copy = self
        copy.searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.categoryStates = categoryStates.filter { $0.value != .neutral }
        
        if let customInterval = copy.customDateInterval,
           Calendar.current.isDate(customInterval.start, inSameDayAs: defaultInterval.start),
           Calendar.current.isDate(customInterval.end, inSameDayAs: defaultInterval.end) {
            copy.customStartDate = nil
            copy.customEndDate = nil
        }
        
        return copy
    }
}

private enum FinanceTransactionTypeFilter: String, CaseIterable, Identifiable {
    case all
    case income
    case expenses
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .all: "Alle"
        case .income: "Einnahmen"
        case .expenses: "Ausgaben"
        }
    }
    
    var systemImage: String {
        switch self {
        case .all: "arrow.up.arrow.down"
        case .income: "arrow.down.circle"
        case .expenses: "arrow.up.circle"
        }
    }
    
    func includes(_ transaction: Transaction) -> Bool {
        switch self {
        case .all: true
        case .income: transaction.amount > 0
        case .expenses: transaction.amount < 0
        }
    }
}

private enum FinanceCategoryFilterState: Equatable {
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
    case weekday
    case monthly

    var id: Self { self }

    var title: String {
        switch self {
        case .categories: "Kategorien"
        case .trend: "Verlauf"
        case .weekday: "Ausgaben nach Wochentag"
        case .monthly: "Einnahmen & Ausgaben je Periode"
        }
    }

    var shortTitle: String {
        switch self {
        case .categories: "Kreis"
        case .trend: "Verlauf"
        case .weekday: "Woche"
        case .monthly: "Monat"
        }
    }

    var systemImage: String {
        switch self {
        case .categories: "chart.pie.fill"
        case .trend: "chart.xyaxis.line"
        case .weekday: "calendar"
        case .monthly: "chart.bar.xaxis"
        }
    }
}

private enum FinancePeriod: String, CaseIterable, Identifiable {
    case last7Days
    case last30Days
    case currentMonth
    case currentYear
    case max
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .last7Days: "7T"
        case .last30Days: "30T"
        case .currentMonth: "Monat"
        case .currentYear: "Jahr"
        case .max: "Max"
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
    
    var days: [Date] {
        Self.days(in: dateInterval)
    }
    
    static func days(in interval: DateInterval) -> [Date] {
        let calendar = Calendar.current
        var result: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        
        while day < interval.end {
            result.append(day)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }
        
        return result
    }
}
