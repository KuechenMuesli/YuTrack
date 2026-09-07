import Charts
import SwiftData
import SwiftUI

// Budgets haben eine eigene Seite, weil sie als Diagramm neben Kreis und Verlauf zu schnell
// unuebersichtlich wurden: mehrere Budgets mit je mehreren Zeitraeumen sind eine Liste, kein
// Diagramm. Hier ist Platz fuer beides -- den aktuellen Stand und den Verlauf davor.
struct FinanceBudgetOverviewView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \FinanceBudget.sortOrder) private var budgets: [FinanceBudget]
    @Query private var expenses: [Transaction]

    @State private var showingNewBudget = false
    @State private var editingBudget: FinanceBudget?
    // Welcher Zeitraum je Budget gezeigt wird. Bewusst einer zur Zeit: taeglich und monatlich
    // nebeneinander sind zwei Aussagen, die sich gegenseitig die Aufmerksamkeit nehmen.
    @State private var selectedPeriods: [UUID: FinanceBudgetPeriod] = [:]

    init() {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .year, value: -3, to: calendar.startOfDay(for: Date()))
            ?? Date.distantPast
        _expenses = Query(filter: #Predicate<Transaction> { $0.date >= start && $0.amount < 0 })
    }

    private var calculatorExpenses: [FinanceBudgetCalculator.Expense] {
        expenses.map {
            FinanceBudgetCalculator.Expense(categoryName: $0.category, amount: $0.amount, date: $0.date)
        }
    }

    var body: some View {
        List {
            if budgets.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Keine Budgets",
                        systemImage: "gauge.with.dots.needle.bottom.50percent",
                        description: Text("Ein Budget fasst eine oder mehrere Kategorien zusammen und bekommt je Zeitraum einen Betrag.")
                    )
                }
            } else {
                ForEach(budgets) { budget in
                    Section {
                        FinanceBudgetCard(
                            budget: budget,
                            expenses: calculatorExpenses,
                            selectedPeriod: periodBinding(for: budget),
                            onEdit: { editingBudget = budget }
                        )
                    }
                }
            }

            Section {
                Button {
                    showingNewBudget = true
                } label: {
                    Label("Budget hinzufügen", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Budgets")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingNewBudget) {
            FinanceBudgetEditorView()
        }
        .sheet(item: $editingBudget) { budget in
            FinanceBudgetEditorView(budget: budget)
        }
    }

    private func periodBinding(for budget: FinanceBudget) -> Binding<FinanceBudgetPeriod> {
        let fallback = budget.limits.first?.period ?? .monthly
        return Binding(
            get: { selectedPeriods[budget.id] ?? fallback },
            set: { selectedPeriods[budget.id] = $0 }
        )
    }
}

private struct FinanceBudgetCard: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    let budget: FinanceBudget
    let expenses: [FinanceBudgetCalculator.Expense]
    @Binding var selectedPeriod: FinanceBudgetPeriod
    let onEdit: () -> Void

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var availablePeriods: [FinanceBudgetPeriod] {
        budget.limits.map(\.period).sorted { $0.sortOrder < $1.sortOrder }
    }

    private var activePeriod: FinanceBudgetPeriod {
        availablePeriods.contains(selectedPeriod) ? selectedPeriod : (availablePeriods.first ?? .monthly)
    }

    private var history: [BudgetHistorySection] {
        FinanceBudgetCalculator.history(
            budget: FinanceBudgetCalculator.Budget(
                id: budget.id,
                name: budget.name,
                categoryNames: budget.categoryNames,
                limits: budget.limits,
                sortOrder: budget.sortOrder
            ),
            period: activePeriod,
            expenses: expenses,
            sectionCount: activePeriod.historySectionCount
        )
    }

    var body: some View {
        let sections = history

        VStack(alignment: .leading, spacing: 12) {
            header

            if availablePeriods.count > 1 {
                Picker("Zeitraum", selection: $selectedPeriod) {
                    ForEach(availablePeriods) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let current = sections.last {
                FinanceBudgetCurrentState(section: current, theme: theme)
            }

            if sections.count > 1 {
                FinanceBudgetHistoryChart(sections: sections, theme: theme)
                FinanceBudgetHistorySummary(sections: sections)
            }
        }
        .padding(.vertical, 4)
    }

    private var header: some View {
        Button(action: onEdit) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(budget.name)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text(budget.categoryNames.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct FinanceBudgetCurrentState: View {
    let section: BudgetHistorySection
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

                Text(section.period.currentPeriodTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: section.fraction)
                .tint(section.isExceeded ? theme.expenseColor : theme.primaryAccent)

            Text(remainderText)
                .font(.caption)
                .foregroundStyle(section.isExceeded ? theme.expenseColor : .secondary)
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

// Der Verlauf ist der eigentliche Grund fuer die eigene Seite: ob man ein Budget haelt, sieht man
// erst an den Abschnitten davor. Die Linie markiert das Limit, die Farbe sagt, wo es gerissen ist.
private struct FinanceBudgetHistoryChart: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let sections: [BudgetHistorySection]
    let theme: AppTheme

    var body: some View {
        Chart {
            ForEach(sections) { section in
                BarMark(
                    x: .value("Zeitraum", section.start, unit: section.period.calendarComponent),
                    y: .value("Ausgaben", section.spent)
                )
                .foregroundStyle(color(for: section))
                .opacity(section.isCurrent ? 0.55 : 1)
                .cornerRadius(3)
            }

            if let limit = sections.first?.limit {
                RuleMark(y: .value("Budget", limit))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
            }
        }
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
        .frame(height: 150)
    }

    // Datum und Uhrzeit werden immer vorher zu einem String formatiert -- SwiftUI wirft die Locale
    // eines FormatStyle sonst weg (siehe CLAUDE.md).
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
}

private struct FinanceBudgetHistorySummary: View {
    let sections: [BudgetHistorySection]

    // Der laufende Abschnitt zaehlt nicht mit: er ist noch nicht vorbei, und ein halb verbrauchter
    // Tag ist weder eingehalten noch gerissen.
    private var completed: [BudgetHistorySection] {
        sections.filter { !$0.isCurrent }
    }

    var body: some View {
        if !completed.isEmpty {
            let kept = completed.count { !$0.isExceeded }
            Text(
                String(
                    format: String(localized: "%1$lld von %2$lld abgeschlossenen Zeiträumen eingehalten"),
                    kept,
                    completed.count
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension FinanceBudgetPeriod {
    // Wie weit der Verlauf zurueckreicht. Bewusst je Zeitraum verschieden: 14 Tage sind ein
    // Gefuehl fuer den Alltag, 12 Monate ein Jahr, und mehr als drei Jahre holt die Abfrage nicht.
    var historySectionCount: Int {
        switch self {
        case .daily: 14
        case .weekly: 8
        case .monthly: 12
        case .yearly: 3
        }
    }
}
