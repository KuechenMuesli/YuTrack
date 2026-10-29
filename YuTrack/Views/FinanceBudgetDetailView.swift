import Charts
import SwiftData
import SwiftUI

// Der Verlauf allein sagt nur *dass* ein Zeitraum gerissen wurde. Die Buchungen darunter sagen
// **wodurch** -- deshalb liegen beide auf derselben Seite, und die Auswahl im Diagramm steuert,
// welcher Abschnitt unten steht.
struct FinanceBudgetDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var budget: FinanceBudget

    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var savingsPots: [FinanceSavingsPot]
    @Query private var expenses: [Transaction]
    @Environment(\.appTheme) private var theme: AppTheme
    // Nur die aelteste Buchung, nicht der ganze Bestand: `fetchLimit` haelt das billig.
    @Query(FinanceBudgetDetailView.firstTransactionDescriptor) private var firstTransaction: [Transaction]

    @State private var selectedSectionStart: Date?
    @State private var sections: [BudgetHistorySection] = []
    @State private var visibleTransactionLimit = FinanceBudgetDetailView.transactionPageSize
    @State private var showingEditor = false
    @State private var editingTransaction: Transaction?
    @State private var shownReceipts: BudgetReceiptRequest?
    @AppStorage(FinanceTransactionSortStorage.key) private var transactionSortRaw = FinanceTransactionSort.default.rawValue

    // Nur so weit zurueck, wie der laengste Zeitraum dieses Budgets es braucht. Vorher holte die
    // Seite pauschal drei Jahre -- bei einem gewachsenen Bestand sind das zehntausende Buchungen,
    // die SwiftData beim Oeffnen alle erzeugt, obwohl ein Tagesbudget vierzehn Tage braucht.
    init(budget: FinanceBudget) {
        self.budget = budget
        let start = FinanceBudgetDetailView.historyStart(for: budget)
        _expenses = Query(filter: #Predicate<Transaction> { $0.date >= start && $0.amount < 0 })
    }

    private static var firstTransactionDescriptor: FetchDescriptor<Transaction> {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    private static func historyStart(for budget: FinanceBudget) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let longest = budget.limits
            .map(\.period)
            .max { $0.sortOrder < $1.sortOrder } ?? .monthly

        return calendar.date(
            byAdding: longest.calendarComponent,
            value: -longest.maximumHistorySectionCount,
            to: today
        ) ?? Date.distantPast
    }

    private static let transactionPageSize = 50

    private var transactionSort: FinanceTransactionSort {
        FinanceTransactionSort(rawValue: transactionSortRaw) ?? .default
    }

    private var sortBinding: Binding<FinanceTransactionSort> {
        Binding(
            get: { transactionSort },
            set: { newSort in
                transactionSortRaw = newSort.rawValue
                visibleTransactionLimit = Self.transactionPageSize
            }
        )
    }

    private var availablePeriods: [FinanceBudgetPeriod] {
        budget.limits.map(\.period).sorted { $0.sortOrder < $1.sortOrder }
    }

    private var activePeriod: FinanceBudgetPeriod {
        budget.activePeriod ?? .monthly
    }

    // Einmal je Aenderung statt bei jeder Body-Auswertung: der Verlauf laeuft ueber den ganzen
    // geladenen Bestand, und `body` wird bei jeder Auswahl im Diagramm neu ausgewertet.
    private func makeSections() -> [BudgetHistorySection] {
        FinanceBudgetCalculator.history(
            budget: FinanceBudgetCalculator.Budget(
                id: budget.id,
                name: budget.name,
                categoryNames: budget.categoryNames,
                    titleFilters: budget.titleFilters,
                    tagFilters: budget.tagFilters,
                limits: budget.limits,
                sortOrder: budget.sortOrder
            ),
            period: activePeriod,
            expenses: expenses.map {
                FinanceBudgetCalculator.Expense(categoryName: $0.category, title: $0.title, tags: $0.tags, amount: $0.amount, date: $0.date)
            },
            sectionCount: activePeriod.maximumHistorySectionCount,
            notBefore: firstTransaction.first?.date
        )
    }

    // Kategorien und Wortfilter stehen nebeneinander -- beides bestimmt, was in dieses Budget faellt.
    private var scopeDescription: String {
        let parts = budget.categoryNames + budget.titleFilters.map { "„\($0)“" }
        return parts.joined(separator: ", ")
    }

    private var recomputeKey: String {
        "\(activePeriod.rawValue)|\(expenses.count)|\(budget.limitsRaw)|\(budget.categoryNamesRaw)|\(budget.titleFiltersRaw)|\(firstTransaction.first?.date.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        let active = activeSection(in: sections)

        List {
            Section {
                if availablePeriods.count > 1 {
                    Picker("Zeitraum", selection: periodBinding) {
                        ForEach(availablePeriods) { period in
                            Text(period.title).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if let active {
                    FinanceBudgetSectionState(
                        section: active,
                        isSelected: selectedSectionStart != nil,
                        theme: theme
                    )
                }

                if sections.count > 1 {
                    FinanceBudgetHistoryChart(
                        sections: sections,
                        selectedStart: $selectedSectionStart,
                        theme: theme
                    )
                    FinanceBudgetChartLegend(sections: sections, theme: theme)
                }
            } header: {
                Text(scopeDescription)
            }

            // Bewusst kein Leerzustand: ein Zeitraum ohne Ausgaben ist ein guter Zeitraum, keine
            // Fehlermeldung. Dann steht dort einfach nichts.
            if let active {
                let matching = transactions(in: active)
                if !matching.isEmpty {
                    Section {
                        // Seitenweise wie die Buchungsliste der Uebersicht: jede Zeile bringt
                        // eigene Abfragen mit, und ein voller Monat auf einmal legt die Seite lahm.
                        ForEach(matching.prefix(visibleTransactionLimit)) { transaction in
                            Button {
                                editingTransaction = transaction
                            } label: {
                                FinanceTransactionRow(
                                    transaction: transaction,
                                    categories: categories,
                                    savingsPots: savingsPots,
                                    onOpenReceipts: { openReceipts(for: transaction) }
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if matching.count > visibleTransactionLimit {
                            Button("Weitere anzeigen") {
                                visibleTransactionLimit += Self.transactionPageSize
                            }
                        }
                    } header: {
                        HStack {
                            Text(sectionTitle(for: active))
                            Spacer()
                            FinanceTransactionSortMenu(sort: sortBinding)
                        }
                    }
                }
            }
        }
        .navigationTitle(budget.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingEditor = true
                    } label: {
                        Label("Budget bearbeiten", systemImage: "pencil")
                    }

                    Button(role: .destructive, action: deleteBudget) {
                        Label("Budget löschen", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            FinanceBudgetEditorView(budget: budget)
        }
        .sheet(item: $editingTransaction) { transaction in
            AddTransactionView(transaction: transaction)
        }
        .sheet(item: $shownReceipts) { request in
            ReceiptViewer(documents: request.documents)
        }
        .task(id: recomputeKey) {
            sections = makeSections()
        }
        .onChange(of: activePeriod) { _, _ in
            selectedSectionStart = nil
            visibleTransactionLimit = Self.transactionPageSize
        }
        .onChange(of: selectedSectionStart) { _, _ in
            visibleTransactionLimit = Self.transactionPageSize
        }
    }

    // Hier wird der Zeitraum gewaehlt, und zwar fuer dieses Budget dauerhaft: die Uebersicht
    // zeigt danach denselben. Gesichert wird sofort, damit die Wahl einen Neustart uebersteht.
    private var periodBinding: Binding<FinanceBudgetPeriod> {
        Binding(
            get: { activePeriod },
            set: { period in
                budget.selectedPeriod = period
                try? modelContext.save()
            }
        )
    }

    // Ohne Auswahl steht der laufende Abschnitt unten -- das ist der Fall, den man beim Oeffnen
    // sehen will.
    private func activeSection(in sections: [BudgetHistorySection]) -> BudgetHistorySection? {
        guard let selectedSectionStart else { return sections.last }
        return sections.first { $0.start == selectedSectionStart } ?? sections.last
    }

    private func transactions(in section: BudgetHistorySection) -> [Transaction] {
        guard let interval = Calendar.current.dateInterval(
            of: section.period.calendarComponent,
            for: section.start
        ) else { return [] }

        let matcher = FinanceBudgetMatcher(
            categoryNames: budget.categoryNames,
            titleFilters: budget.titleFilters,
            tagFilters: budget.tagFilters
        )
        let matching = expenses
            .filter { interval.contains($0.date) && matcher.matches(categoryName: $0.category, title: $0.title, tags: $0.tags) }
        return transactionSort.sorted(matching)
    }

    private func sectionTitle(for section: BudgetHistorySection) -> String {
        section.isCurrent
            ? String(format: String(localized: "Buchungen %@"), section.period.currentPeriodTitle)
            : String(localized: "Buchungen im gewählten Zeitraum")
    }

    private func openReceipts(for transaction: Transaction) {
        let documents = transaction.attachments
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap(ReceiptDocument.init)
        guard !documents.isEmpty else { return }
        shownReceipts = BudgetReceiptRequest(documents: documents)
    }

    private func deleteBudget() {
        modelContext.delete(budget)
        try? modelContext.save()
        dismiss()
    }

}

private struct BudgetReceiptRequest: Identifiable {
    let id = UUID()
    let documents: [ReceiptDocument]
}

private struct FinanceBudgetSectionState: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let section: BudgetHistorySection
    let isSelected: Bool
    let theme: AppTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(section.spent, format: .currency(code: "EUR"))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(section.isExceeded ? theme.expenseColor : .primary)

                Text(verbatim: "/")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text(section.limit, format: .currency(code: "EUR"))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: section.fraction)
                .tint(section.isExceeded ? theme.expenseColor : theme.primaryAccent)

            Text(remainderText)
                .font(.caption)
                .foregroundStyle(section.isExceeded ? theme.expenseColor : .secondary)
        }
        .padding(.vertical, 2)
    }

    private var label: String {
        guard isSelected && !section.isCurrent else { return section.period.currentPeriodTitle }
        return section.start.formatted(DateDisplay.styled(sectionFormat, format: dateDisplayFormat))
    }

    private var sectionFormat: Date.FormatStyle {
        switch section.period {
        case .daily, .weekly: .dateTime.day().month(.abbreviated)
        case .monthly: .dateTime.month(.wide).year()
        case .yearly: .dateTime.year()
        }
    }

    private var remainderText: String {
        let amount = (section.isExceeded ? section.overspend : (section.limit - section.spent))
            .formatted(.currency(code: "EUR"))
        return section.isExceeded
            ? String(format: String(localized: "%@ über dem Budget"), amount)
            : String(format: String(localized: "%@ übrig"), amount)
    }
}

// Die Auswahl bleibt nach dem Loslassen stehen -- wie in den anderen Finanzdiagrammen. Geaendert
// wird dabei nur die Auswahl, nie die Datenquelle des Charts (siehe die Notiz zu Swift Charts in
// CLAUDE.md).
private struct FinanceBudgetHistoryChart: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let sections: [BudgetHistorySection]
    @Binding var selectedStart: Date?
    let theme: AppTheme

    var body: some View {
        Chart {
            ForEach(sections) { section in
                BarMark(
                    x: .value("Zeitraum", section.start, unit: section.period.calendarComponent),
                    y: .value("Ausgaben", section.spent)
                )
                .foregroundStyle(color(for: section))
                .opacity(opacity(for: section))
                .cornerRadius(3)
            }

            if let limit = sections.first?.limit {
                RuleMark(y: .value("Budget", limit))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .foregroundStyle(theme.expenseColor.opacity(0.9))
            }

            if let average = FinanceBudgetCalculator.averageSpent(in: sections) {
                RuleMark(y: .value("Durchschnitt", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .foregroundStyle(.secondary)
            }
        }
        .chartXSelection(value: selectionBinding)
        // Tipp oder Halten waehlt den Abschnitt, Halten wandert mit; ein senkrechter Wisch
        // scrollt die Seite, ein waagerechter das Diagramm.
        .chartTapOrHoldSelection(
            tap: { proxy, x in proxy.selectXValue(at: x) },
            scrubBegan: { proxy, x in proxy.selectXValue(at: x) },
            scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
            scrubEnded: { _ in },
            scrubKey: { proxy, x in
                (proxy.value(atX: x) as Date?).flatMap(section(containing:))?.start
            }
        )
        // Sichtbar sind die letzten Abschnitte; weiter zurueck kommt man durch Scrollen. Der
        // Bestand reicht so weit, wie geladen wurde -- laengstens bis zur ersten Buchung.
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: visibleDomain)
        .chartScrollPosition(initialX: initialScrollPosition)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(DateDisplay.styled(axisFormat, format: dateDisplayFormat)))
                    }
                }
            }
        }
        .frame(height: 170)
        .padding(.vertical, 4)
    }

    // Charts meldet den rohen Zeitpunkt unter dem Finger; gebraucht wird der Abschnitt, in den er
    // faellt. Ohne dieses Einrasten waehlte ein Tippen zwischen zwei Balken gar nichts aus.
    private var selectionBinding: Binding<Date?> {
        Binding(
            get: { selectedStart },
            set: { newValue in
                guard let newValue else { return }
                let start = section(containing: newValue)?.start
                guard start != selectedStart else { return }
                selectedStart = start
            }
        )
    }

    private func section(containing date: Date) -> BudgetHistorySection? {
        sections.min { lhs, rhs in
            abs(lhs.start.timeIntervalSince(date)) < abs(rhs.start.timeIntervalSince(date))
        }
    }

    private var period: FinanceBudgetPeriod {
        sections.first?.period ?? .monthly
    }

    private var visibleDomain: TimeInterval {
        period.visibleDomainLength
    }

    // Beim Oeffnen steht der juengste Abschnitt rechts -- man schaut auf das Jetzt und scrollt von
    // dort in die Vergangenheit.
    private var initialScrollPosition: Date {
        guard let last = sections.last?.start else { return Date() }
        return last.addingTimeInterval(-visibleDomain)
    }

    private var axisFormat: Date.FormatStyle {
        switch sections.first?.period ?? .monthly {
        case .daily, .weekly: .dateTime.day().month(.abbreviated)
        case .monthly: .dateTime.month(.abbreviated)
        case .yearly: .dateTime.year()
        }
    }

    private func color(for section: BudgetHistorySection) -> Color {
        section.isExceeded ? theme.expenseColor : theme.primaryAccent
    }

    private func opacity(for section: BudgetHistorySection) -> Double {
        if let selectedStart {
            return section.start == selectedStart ? 1 : 0.35
        }
        return section.isCurrent ? 0.55 : 1
    }
}

// Zwei gestrichelte Linien ohne Beschriftung sind zwei Raetsel. Die Legende steht bewusst unter
// dem Diagramm statt als `chartForegroundStyleScale`: die Linien sind RuleMarks, und ihre Werte
// gehoeren gleich mit dazu -- die Zahl daneben ist die halbe Auskunft.
private struct FinanceBudgetChartLegend: View {
    let sections: [BudgetHistorySection]
    let theme: AppTheme

    var body: some View {
        HStack(spacing: 16) {
            if let limit = sections.first?.limit {
                entry(
                    dash: [5, 3],
                    width: 1.5,
                    color: theme.expenseColor.opacity(0.9),
                    label: String(
                        format: String(localized: "Budget %@"),
                        limit.formatted(.currency(code: "EUR"))
                    )
                )
            }

            if let average = FinanceBudgetCalculator.averageSpent(in: sections) {
                entry(
                    dash: [2, 3],
                    width: 1,
                    color: .secondary,
                    label: String(
                        format: String(localized: "Durchschnitt %@"),
                        average.formatted(.currency(code: "EUR"))
                    )
                )
            }

            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func entry(dash: [CGFloat], width: CGFloat, color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Line()
                .stroke(color, style: StrokeStyle(lineWidth: width, dash: dash))
                .frame(width: 18, height: 1)
            Text(label)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
