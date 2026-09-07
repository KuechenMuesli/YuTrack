import SwiftData
import SwiftUI
import UIKit

// Die Uebersicht zeigt je Budget nur den Stand -- Verlauf und Buchungen liegen eine Ebene tiefer.
// Mit mehreren Budgets zu je mehreren Zeitraeumen war alles auf einer Seite genau das, was zuvor
// als Diagramm unuebersichtlich wurde.
struct FinanceBudgetOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FinanceBudget.sortOrder) private var budgets: [FinanceBudget]
    @Query private var expenses: [Transaction]

    @State private var showingNewBudget = false
    @State private var selectedPeriods: [UUID: FinanceBudgetPeriod] = [:]
    // Einmal je Aenderung berechnet statt in jeder Karte bei jeder Body-Auswertung: der Durchlauf
    // geht ueber den gesamten geladenen Bestand, und mehrere Karten vervielfachen ihn.
    @State private var currentSections: [UUID: BudgetHistorySection] = [:]

    init() {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .year, value: -1, to: calendar.startOfDay(for: Date()))
            ?? Date.distantPast
        _expenses = Query(filter: #Predicate<Transaction> { $0.date >= start && $0.amount < 0 })
    }

    private var recomputeKey: String {
        let periods = budgets
            .map { "\($0.id)\(selectedPeriods[$0.id]?.rawValue ?? "")\($0.limitsRaw)\($0.categoryNamesRaw)\($0.titleFiltersRaw)" }
            .joined()
        return "\(expenses.count)|\(periods)"
    }

    private func recomputeSections() -> [UUID: BudgetHistorySection] {
        let calculatorExpenses = expenses.map {
            FinanceBudgetCalculator.Expense(categoryName: $0.category, title: $0.title, amount: $0.amount, date: $0.date)
        }

        var result: [UUID: BudgetHistorySection] = [:]
        for budget in budgets {
            let periods = budget.limits.map(\.period).sorted { $0.sortOrder < $1.sortOrder }
            let selected = selectedPeriods[budget.id]
            let period = selected.flatMap { periods.contains($0) ? $0 : nil } ?? periods.first
            guard let period else { continue }

            result[budget.id] = FinanceBudgetCalculator.history(
                budget: FinanceBudgetCalculator.Budget(
                    id: budget.id,
                    name: budget.name,
                    categoryNames: budget.categoryNames,
                    titleFilters: budget.titleFilters,
                    limits: budget.limits,
                    sortOrder: budget.sortOrder
                ),
                period: period,
                expenses: calculatorExpenses,
                sectionCount: 1
            ).last
        }
        return result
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
                // Alle Karten in **einem** ForEach: ueber Abschnittsgrenzen hinweg kann SwiftUI
                // nicht verschieben, und `onMove` braucht genau diese eine Liste. Den Abstand
                // zwischen den Karten macht deshalb der Zeilen-Einzug, nicht der Abschnitt.
                Section {
                    ForEach(budgets) { budget in
                        FinanceBudgetOverviewCard(
                            budget: budget,
                            current: currentSections[budget.id],
                            selectedPeriod: periodBinding(for: budget)
                        )
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                    .onMove(perform: moveBudgets)
                    .onDelete(perform: deleteBudgets)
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
        .navigationDestination(for: FinanceBudget.self) { budget in
            FinanceBudgetDetailView(budget: budget, selectedPeriod: storedPeriodBinding(for: budget))
        }
        .sheet(isPresented: $showingNewBudget) {
            FinanceBudgetEditorView()
        }
        .task(id: recomputeKey) {
            currentSections = recomputeSections()
        }
    }

    // Ohne Bearbeitungsmodus: in einer `List` mit `onMove` haelt ein langer Druck die Karte auf
    // und zieht sie mit -- ein Tippen navigiert weiterhin in die Detailseite.
    private func moveBudgets(from source: IndexSet, to destination: Int) {
        var ordered = budgets
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, budget) in ordered.enumerated() where budget.sortOrder != index {
            budget.sortOrder = index
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
    }

    private func deleteBudgets(at offsets: IndexSet) {
        for index in offsets where budgets.indices.contains(index) {
            modelContext.delete(budgets[index])
        }
        try? modelContext.save()
    }

    private func storedPeriodBinding(for budget: FinanceBudget) -> Binding<FinanceBudgetPeriod?> {
        Binding(
            get: { selectedPeriods[budget.id] },
            set: { selectedPeriods[budget.id] = $0 }
        )
    }

    private func periodBinding(for budget: FinanceBudget) -> Binding<FinanceBudgetPeriod> {
        let fallback = budget.limits.first?.period ?? .monthly
        return Binding(
            get: { selectedPeriods[budget.id] ?? fallback },
            set: { selectedPeriods[budget.id] = $0 }
        )
    }
}

private struct FinanceBudgetOverviewCard: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    let budget: FinanceBudget
    let current: BudgetHistorySection?
    @Binding var selectedPeriod: FinanceBudgetPeriod

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var availablePeriods: [FinanceBudgetPeriod] {
        budget.limits.map(\.period).sorted { $0.sortOrder < $1.sortOrder }
    }

    // Kategorien und Wortfilter stehen nebeneinander -- beides bestimmt, was hineinfaellt.
    private var scopeDescription: String {
        (budget.categoryNames + budget.titleFilters.map { "„\($0)“" }).joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: budget) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(budget.name)
                        .font(.headline)

                    Text(scopeDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if availablePeriods.count > 1 {
                Picker("Zeitraum", selection: $selectedPeriod) {
                    ForEach(availablePeriods) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let current {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(current.spent, format: .currency(code: "EUR"))
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(current.isExceeded ? theme.expenseColor : .primary)

                        Text(verbatim: "/")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Text(current.limit, format: .currency(code: "EUR"))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 4)

                        Text(current.period.currentPeriodTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: current.fraction)
                        .tint(current.isExceeded ? theme.expenseColor : theme.primaryAccent)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

nonisolated enum FinanceBudgetDestination: Hashable {
    case overview
}

// Der Einstieg gehoert sichtbar in die Uebersicht, nicht als kleines Symbol neben den Export --
// dort sagt kein Icon, dass dahinter Budgets liegen. Die Zeile traegt gleich mit, wie es steht.
struct FinanceBudgetLink: View {
    @Query(sort: \FinanceBudget.sortOrder) private var budgets: [FinanceBudget]
    @Query private var expenses: [Transaction]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    init() {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .month, value: -1, to: calendar.startOfDay(for: Date()))
            ?? Date.distantPast
        _expenses = Query(filter: #Predicate<Transaction> { $0.date >= start && $0.amount < 0 })
    }

    @State private var progress: [BudgetProgress] = []

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    private var recomputeKey: String {
        "\(expenses.count)|\(budgets.map { $0.limitsRaw + $0.categoryNamesRaw + $0.titleFiltersRaw }.joined())"
    }

    // Diese Zeile sitzt im Kopf der Finanzuebersicht, deren Body oft neu ausgewertet wird. Die
    // Auswertung laeuft deshalb nur bei einer echten Aenderung, nicht bei jedem Neuzeichnen.
    private func recomputeProgress() -> [BudgetProgress] {
        FinanceBudgetCalculator.progress(
            budgets: budgets.map {
                FinanceBudgetCalculator.Budget(
                    id: $0.id,
                    name: $0.name,
                    categoryNames: $0.categoryNames,
                    titleFilters: $0.titleFilters,
                    limits: $0.limits,
                    sortOrder: $0.sortOrder
                )
            },
            expenses: expenses.map {
                FinanceBudgetCalculator.Expense(categoryName: $0.category, title: $0.title, amount: $0.amount, date: $0.date)
            }
        )
    }

    var body: some View {
        let items = progress
        let exceeded = items.count { $0.isExceeded }

        NavigationLink(value: FinanceBudgetDestination.overview) {
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                    .foregroundStyle(exceeded > 0 ? theme.expenseColor : theme.primaryAccent)

                Text("Budgets")

                Spacer(minLength: 8)

                if !items.isEmpty {
                    Text(summary(total: items.count, exceeded: exceeded))
                        .font(.caption)
                        .foregroundStyle(exceeded > 0 ? theme.expenseColor : .secondary)
                }
            }
        }
        .task(id: recomputeKey) {
            progress = recomputeProgress()
        }
    }

    private func summary(total: Int, exceeded: Int) -> String {
        exceeded > 0
            ? String(format: String(localized: "%lld überschritten"), exceeded)
            : String(format: String(localized: "%lld im Rahmen"), total)
    }
}
