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
                case .spending:
                    FinanceDailySpendingChart(points: dailyPoints)
                }
            }
            .frame(height: 340)
            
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
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    private func generateColors(count: Int) -> [Color] {
        let baseColors: [Color] = [
            theme.primaryAccent,
            theme.proteinColor,
            theme.carbColor,
            theme.fatColor
        ]
        
        if count == 0 { return [] }
        
        var generatedColors: [Color] = []
        for i in 0..<count {
            let baseColor = baseColors[i % baseColors.count]
            let cycle = i / baseColors.count
            
            if cycle == 0 {
                generatedColors.append(baseColor)
            } else {
                let opacity = max(0.2, 1.0 - (Double(cycle) * 0.3))
                generatedColors.append(baseColor.opacity(opacity))
            }
        }
        return generatedColors
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(title: "Ausgaben nach Kategorie", subtitle: "Tippe ein Segment zum Filtern")
            
            if slices.isEmpty {
                ContentUnavailableView("Keine Ausgaben", systemImage: "chart.pie")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart(slices) { slice in
                    SectorMark(
                        angle: .value("Betrag", slice.amount),
                        innerRadius: .ratio(0.58),
                        angularInset: 1.5
                    )
                    .foregroundStyle(by: .value("Kategorie", slice.label))
                    .opacity(selectedCategory == nil || selectedCategory == slice.category ? 1 : 0.35)
                }
                .chartForegroundStyleScale(
                    domain: slices.map(\.label),
                    range: generateColors(count: slices.count)
                )
                .chartAngleSelection(value: $selectedPieValue)
                .chartLegend(position: .bottom, alignment: .center, spacing: 8)
                .onChange(of: selectedPieValue) { _, newValue in
                    guard let newValue else { return }
                    selectedCategory = category(for: newValue)
                }
                .frame(minHeight: 220)
            }
        }
        .padding(.bottom, 28)
    }
    
    private func category(for selectedValue: Double) -> String? {
        var runningTotal = 0.0
        for slice in slices {
            runningTotal += slice.amount
            if selectedValue <= runningTotal {
                return slice.category
            }
        }
        return slices.last?.category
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

private struct FinanceDailySpendingChart: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    let points: [FinanceDailyPoint]
    @State private var selectedDate: Date?
    
    private var theme: AppTheme { settings.first?.theme ?? .standard }
    
    private var chartData: FinanceSpendingChartData {
        FinanceSpendingChartData(points: points)
    }
    
    private var selectedBucket: FinanceSpendingBucket? {
        guard !chartData.buckets.isEmpty else { return nil }
        guard let selectedDate else { return chartData.buckets.last }
        return chartData.buckets.nearest(to: selectedDate)
    }
    
    var body: some View {
        let chartData = chartData
        let selectedBucket = selectedBucket
        
        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(
                title: "Tägliche Ausgaben",
                subtitle: selectedBucket?.title ?? "Ausgaben pro Tag mit Durchschnitt"
            )
            
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chartData.granularity == .day ? "Ausgaben" : "Ø Ausgaben")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(selectedBucket?.expenses.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR")) ?? "-")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.expenseColor)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("Durchschnitt")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(chartData.averageExpenses.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR")))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            
            if chartData.buckets.allSatisfy({ $0.expenses == 0 }) {
                ContentUnavailableView("Keine Ausgaben", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Chart {
                    ForEach(chartData.buckets) { bucket in
                        RectangleMark(
                            xStart: .value("Start", bucket.barStartDate),
                            xEnd: .value("Ende", bucket.barEndDate),
                            yStart: .value("Basis", 0),
                            yEnd: .value("Ausgaben", bucket.expenses)
                        )
                        .foregroundStyle(bucket.id == selectedBucket?.id ? theme.expenseColor : theme.expenseColor.opacity(0.72))
                        .cornerRadius(3)
                    }
                    
                    RuleMark(y: .value("Durchschnitt", chartData.averageExpenses))
                        .foregroundStyle(.secondary.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    
                    if let selectedBucket {
                        RuleMark(x: .value("Auswahl", selectedBucket.midDate))
                            .foregroundStyle(.secondary.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(minHeight: 190)
            }
        }
    }
}

private struct FinanceSpendingChartData {
    let buckets: [FinanceSpendingBucket]
    let averageExpenses: Double
    let granularity: FinanceChartGranularity
    
    init(points: [FinanceDailyPoint]) {
        granularity = FinanceChartGranularity.forDayCount(points.count)
        buckets = granularity.buckets(from: points)
        averageExpenses = buckets.isEmpty ? 0 : buckets.reduce(0) { $0 + $1.expenses } / Double(buckets.count)
    }
}

private struct FinanceSpendingBucket: Identifiable {
    let date: Date
    let endDate: Date
    let displayEndDate: Date
    let expenses: Double
    let granularity: FinanceChartGranularity
    
    var id: Date { date }
    
    var midDate: Date {
        date.addingTimeInterval(endDate.timeIntervalSince(date) / 2)
    }
    
    var barStartDate: Date {
        insetDate(fromStart: true)
    }
    
    var barEndDate: Date {
        insetDate(fromStart: false)
    }
    
    private func insetDate(fromStart: Bool) -> Date {
        let interval = endDate.timeIntervalSince(date)
        guard interval > 0 else { return date }
        let inset = interval * 0.08
        return fromStart ? date.addingTimeInterval(inset) : endDate.addingTimeInterval(-inset)
    }
    
    var title: String {
        if Calendar.current.isDate(date, inSameDayAs: displayEndDate) {
            return date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "de_DE")))
        }
        return "\(date.formatted(.dateTime.day().month().year().locale(Locale(identifier: "de_DE")))) bis \(displayEndDate.formatted(.dateTime.day().month().year().locale(Locale(identifier: "de_DE"))))"
    }
}

private enum FinanceChartGranularity {
    case day
    case week
    case month
    
    static func forDayCount(_ dayCount: Int) -> Self {
        if dayCount > 180 { return .month }
        if dayCount > 45 { return .week }
        return .day
    }
    
    func buckets(from points: [FinanceDailyPoint]) -> [FinanceSpendingBucket] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: points) { point in
            bucketStart(for: point.date, calendar: calendar)
        }
        
        return grouped.keys.sorted().map { start in
            let bucketPoints = grouped[start, default: []]
            let totalExpenses = bucketPoints.reduce(0) { $0 + $1.expenses }
            let displayEndDate = bucketPoints.map(\.date).max() ?? start
            let expenses = self == .day ? totalExpenses : totalExpenses / Double(max(bucketPoints.count, 1))
            return FinanceSpendingBucket(
                date: start,
                endDate: bucketEnd(for: start, calendar: calendar),
                displayEndDate: displayEndDate,
                expenses: expenses,
                granularity: self
            )
        }
    }
    
    private func bucketStart(for date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        case .month:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        }
    }
    
    private func bucketEnd(for start: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.date(byAdding: .day, value: 1, to: start) ?? start
        case .week:
            return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: start) ?? start
        }
    }
}

private extension Array where Element == FinanceSpendingBucket {
    func nearest(to date: Date) -> FinanceSpendingBucket? {
        guard !isEmpty else { return nil }
        return self.min { lhs, rhs in
            abs(lhs.date.timeIntervalSince(date)) < abs(rhs.date.timeIntervalSince(date))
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
    let category: String
    let emoji: String
    let amount: Double
    
    var id: String { category }
    var label: String { "\(emoji) \(category)" }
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
    case spending
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .categories: "Kategorien"
        case .trend: "Verlauf"
        case .spending: "Tagesausgaben"
        }
    }
    
    var shortTitle: String {
        switch self {
        case .categories: "Kreis"
        case .trend: "Verlauf"
        case .spending: "Tage"
        }
    }
    
    var systemImage: String {
        switch self {
        case .categories: "chart.pie.fill"
        case .trend: "chart.xyaxis.line"
        case .spending: "chart.bar.fill"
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
