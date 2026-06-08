import SwiftUI
import SwiftData
import Charts

struct FinanceView: View {
    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]
    @Environment(\.modelContext) private var modelContext
    
    @State private var showingAddSheet = false
    @State private var editingTransaction: Transaction?
    @State private var selectedPeriod: FinancePeriod = .last30Days
    @State private var selectedChart: FinanceChartKind = .categories
    @State private var selectedCategory: String?
    @State private var selectedPieValue: Double?
    @State private var showingAdvancedFilters = false
    @State private var filterState = FinanceFilterState()
    
    private var activeInterval: DateInterval {
        filterState.customDateInterval ?? selectedPeriod.dateInterval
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
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingAdvancedFilters = true
                    } label: {
                        Image(systemName: filterState.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.title2)
                    }
                    .tint(filterState.isActive ? .blue : nil)
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                }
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
                    defaultInterval: selectedPeriod.dateInterval
                )
            }
            .onAppear {
                seedCategoriesIfNeeded()
                materializeRecurringTransactions()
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
}

private struct FinanceOverviewHeader: View {
    @Binding var selectedPeriod: FinancePeriod
    @Binding var selectedChart: FinanceChartKind
    @Binding var selectedCategory: String?
    @Binding var selectedPieValue: Double?
    
    let periodTransactions: [Transaction]
    let expenseSlices: [CategoryExpenseSlice]
    let dailyPoints: [FinanceDailyPoint]
    let totalIncome: Double
    let totalExpenses: Double
    let balance: Double
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Zeitraum", selection: $selectedPeriod) {
                ForEach(FinancePeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            
            HStack(spacing: 12) {
                FinanceMetric(title: "Einnahmen", amount: totalIncome, color: .green)
                FinanceMetric(title: "Ausgaben", amount: totalExpenses, color: .red)
                FinanceMetric(title: "Saldo", amount: balance, color: balance >= 0 ? .green : .red)
            }
            
            TabView(selection: $selectedChart) {
                FinanceCategoryPieChart(
                    slices: expenseSlices,
                    selectedCategory: $selectedCategory,
                    selectedPieValue: $selectedPieValue
                )
                .tag(FinanceChartKind.categories)
                
                FinanceIncomeExpenseLineChart(points: dailyPoints)
                    .tag(FinanceChartKind.trend)
                
                FinanceDailyBalanceChart(points: dailyPoints)
                    .tag(FinanceChartKind.balance)
            }
            .frame(height: 340)
            .tabViewStyle(.page(indexDisplayMode: .never))
            
            FinanceChartPageIndicator(selectedChart: $selectedChart)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, -4)
            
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
    }
}

private struct FinanceChartPageIndicator: View {
    @Binding var selectedChart: FinanceChartKind
    
    var body: some View {
        HStack(spacing: 8) {
            ForEach(FinanceChartKind.allCases) { chart in
                Circle()
                    .fill(chart == selectedChart ? Color.primary : Color.secondary.opacity(0.45))
                    .frame(width: chart == selectedChart ? 8 : 7, height: chart == selectedChart ? 8 : 7)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedChart = chart
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Diagramm \(selectedChart.title)")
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
    let slices: [CategoryExpenseSlice]
    @Binding var selectedCategory: String?
    @Binding var selectedPieValue: Double?
    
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
    let points: [FinanceDailyPoint]
    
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
            ChartTitle(title: "Einnahmen & Ausgaben", subtitle: "Kumuliert im gewählten Zeitraum")
            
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
                        .foregroundStyle(.green)
                        .interpolationMethod(.linear)
                        
                        LineMark(
                            x: .value("Tag", point.date),
                            y: .value("Betrag", point.expenses),
                            series: .value("Typ", "Ausgaben")
                        )
                        .foregroundStyle(.red)
                        .interpolationMethod(.linear)
                    }
                }
                .chartLegend(position: .bottom)
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(minHeight: 220)
            }
        }
        .padding(.bottom, 28)
    }
}

private struct FinanceDailyBalanceChart: View {
    let points: [FinanceDailyPoint]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChartTitle(title: "Tages-Saldo", subtitle: "Netto-Bewegung pro Tag")
            
            if points.allSatisfy({ $0.balance == 0 }) {
                ContentUnavailableView("Keine Salden", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart(points) { point in
                    BarMark(
                        x: .value("Tag", point.date),
                        y: .value("Saldo", point.balance)
                    )
                    .foregroundStyle(point.balance >= 0 ? Color.green : Color.red)
                    .cornerRadius(3)
                    
                    RuleMark(y: .value("Null", 0))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(minHeight: 220)
            }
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
    let transaction: Transaction
    let categories: [TransactionCategory]
    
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
                .foregroundStyle(transaction.amount < 0 ? Color.primary : Color.green)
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
    case balance
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .categories: "Kategorien"
        case .trend: "Verlauf"
        case .balance: "Tages-Saldo"
        }
    }
    
    var systemImage: String {
        switch self {
        case .categories: "chart.pie.fill"
        case .trend: "chart.xyaxis.line"
        case .balance: "chart.bar.fill"
        }
    }
}

private enum FinancePeriod: String, CaseIterable, Identifiable {
    case last7Days
    case last30Days
    case currentMonth
    case currentYear
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .last7Days: "7T"
        case .last30Days: "30T"
        case .currentMonth: "Monat"
        case .currentYear: "Jahr"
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
