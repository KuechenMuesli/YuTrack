import SwiftData
import SwiftUI
import UIKit

struct FinanceBudgetEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceBudget.sortOrder) private var budgets: [FinanceBudget]

    @State private var name: String
    @State private var selectedCategoryNames: Set<String>
    @State private var titleFilters: [String]
    @Environment(\.appTheme) private var theme: AppTheme
    @State private var limits: [FinanceBudgetLimit]
    @State private var tagFilters: [String]
    @Query private var transactions: [Transaction]

    private let budget: FinanceBudget?

    init(budget: FinanceBudget? = nil) {
        self.budget = budget
        _name = State(initialValue: budget?.name ?? "")
        _selectedCategoryNames = State(initialValue: Set(budget?.categoryNames ?? []))
        _titleFilters = State(initialValue: budget?.titleFilters ?? [])
        // Ein neues Budget bringt seinen Zeitraum schon mit: der haeufige Fall ist ein
        // Monatsbetrag, und "+ Zeitraum" davor war ein Tap, den niemand auslassen kann.
        _limits = State(initialValue: budget?.limits ?? [FinanceBudgetLimit(period: .monthly, amount: 0)])
        _tagFilters = State(initialValue: budget?.tagFilters ?? [])
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedTitleFilters: [String] {
        titleFilters
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // Ein Betrag von 0 waere kein Budget -- `FinanceBudgetLimit.encode` wirft ihn ohnehin weg,
    // also darf er hier auch nicht als gueltige Eingabe durchgehen. Kategorien und Wortfilter
    // sind gleichwertig: eines von beiden genuegt.
    private var canSave: Bool {
        !trimmedName.isEmpty
            && !(selectedCategoryNames.isEmpty && cleanedTitleFilters.isEmpty && cleanedTagFilters.isEmpty)
            && limits.contains { $0.amount > 0 }
    }

    private var cleanedTagFilters: [String] {
        FinanceTagList.decode(FinanceTagList.encode(tagFilters))
    }

    // Hier wird nichts Neues erfunden: ein Budget auf einen Tag, den keine Buchung traegt, zaehlte
    // nie etwas. Angeboten wird deshalb genau das, was schon vergeben ist -- haeufigste zuerst.
    private var availableTags: [String] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for transaction in transactions {
            for tag in transaction.tags {
                counts[FinanceTagList.comparisonKey(tag), default: (tag, 0)].count += 1
            }
        }

        let candidates = counts.values.map {
            FinanceTagSuggestionRanker.Candidate(tag: $0.tag, usageCount: $0.count)
        }
        return FinanceTagSuggestionRanker.ranked(candidates, query: "", limit: 100)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Budget") {
                    TextField("Name", text: $name)
                }

                Section {
                    FinanceBudgetLimitEditor(limits: $limits)
                } header: {
                    Text("Beträge")
                } footer: {
                    Text("Jeder Zeitraum zählt für sich: ein Tagesbetrag gilt für heute, ein Monatsbetrag für den laufenden Monat.")
                }

                Section {
                    FinanceBudgetTitleFilterEditor(filters: $titleFilters)
                } header: {
                    Text("Wortfilter")
                } footer: {
                    Text("Zusätzlich zählt jede Buchung, deren Beschreibung eines dieser Wörter enthält – Groß- und Kleinschreibung egal, Wortteile genügen. „Ticket“ nimmt also auch „Konzerttickets“ mit. Eine Buchung zählt höchstens einmal.")
                }

                FinanceTagFilterSection(
                    selected: $tagFilters,
                    available: availableTags,
                    accent: theme.primaryAccent
                )

                Section {
                    ForEach(categories) { category in
                        Button {
                            toggle(category.name)
                        } label: {
                            HStack {
                                Text("\(category.emoji) \(category.name)")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selectedCategoryNames.contains(category.name) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Kategorien")
                } footer: {
                    Text("Alle Ausgaben der gewählten Kategorien zählen zusammen gegen dieses Budget.")
                }

                if budget != nil {
                    Section {
                        Button("Budget löschen", role: .destructive, action: deleteBudget)
                    }
                }
            }
            .navigationTitle(budget == nil ? "Budget erstellen" : "Budget bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(budget == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func toggle(_ categoryName: String) {
        if selectedCategoryNames.contains(categoryName) {
            selectedCategoryNames.remove(categoryName)
        } else {
            selectedCategoryNames.insert(categoryName)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }

    // Die Reihenfolge der Kategorien folgt der Kategorieliste, nicht der Reihenfolge des Antippens
    // -- so steht dieselbe Auswahl ueberall gleich.
    private var orderedSelection: [String] {
        categories.map(\.name).filter { selectedCategoryNames.contains($0) }
    }

    private func save() {
        if let budget {
            budget.name = trimmedName
            budget.categoryNames = orderedSelection
            budget.titleFilters = cleanedTitleFilters
            budget.tagFilters = cleanedTagFilters
            budget.limits = limits
        } else {
            let nextSortOrder = (budgets.map(\.sortOrder).max() ?? -1) + 1
            let created = FinanceBudget(
                name: trimmedName,
                categoryNames: orderedSelection,
                titleFilters: cleanedTitleFilters,
                tagFilters: cleanedTagFilters,
                limits: limits,
                sortOrder: nextSortOrder
            )
            created.selectedPeriod = created.limits.first { $0.period == .monthly }?.period
                ?? created.limits.first?.period
            modelContext.insert(created)
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }

    private func deleteBudget() {
        guard let budget else { return }
        modelContext.delete(budget)
        try? modelContext.save()
        dismiss()
    }
}

// Dasselbe Muster wie `RecurringReminderEditor`: kein Vorrat an Schaltern, sondern eine Zeile je
// Betrag und darunter "+ Zeitraum". Ein Zeitraum kann nur einmal vorkommen, deshalb bietet das
// Menue jeweils nur an, was noch frei ist.
private struct FinanceBudgetLimitEditor: View {
    @Binding var limits: [FinanceBudgetLimit]

    private var addablePeriod: FinanceBudgetPeriod? {
        FinanceBudgetPeriod.allCases.first { period in
            !limits.contains { $0.period == period }
        }
    }

    var body: some View {
        ForEach(Array(limits.enumerated()), id: \.element.period) { index, limit in
            HStack(spacing: 12) {
                Picker("Zeitraum", selection: periodBinding(at: index)) {
                    ForEach(options(for: limit.period)) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Spacer(minLength: 0)

                CentAmountInput(cents: centsBinding(at: index), fontSize: 22, autoFocus: false)
                    .fixedSize()

                Button {
                    remove(at: index)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Betrag entfernen")
            }
        }

        if addablePeriod != nil {
            Button(action: add) {
                Label("Zeitraum", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderless)
        }
    }

    private func options(for period: FinanceBudgetPeriod) -> [FinanceBudgetPeriod] {
        FinanceBudgetPeriod.allCases.filter { candidate in
            candidate == period || !limits.contains { $0.period == candidate }
        }
    }

    private func periodBinding(at index: Int) -> Binding<FinanceBudgetPeriod> {
        Binding(
            get: { limits.indices.contains(index) ? limits[index].period : .monthly },
            set: { newPeriod in
                guard limits.indices.contains(index),
                      !limits.contains(where: { $0.period == newPeriod })
                else { return }
                limits[index] = FinanceBudgetLimit(period: newPeriod, amount: limits[index].amount)
            }
        )
    }

    private func centsBinding(at index: Int) -> Binding<Int> {
        Binding(
            get: {
                guard limits.indices.contains(index) else { return 0 }
                return Int((limits[index].amount * 100).rounded())
            },
            set: { newCents in
                guard limits.indices.contains(index) else { return }
                limits[index] = FinanceBudgetLimit(
                    period: limits[index].period,
                    amount: Double(newCents) / 100
                )
            }
        )
    }

    private func add() {
        guard let addablePeriod else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            limits.append(FinanceBudgetLimit(period: addablePeriod, amount: 0))
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func remove(at index: Int) {
        guard limits.indices.contains(index) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            limits.remove(at: index)
        }
    }
}

private struct FinanceBudgetTitleFilterEditor: View {
    @Binding var filters: [String]
    @FocusState private var focusedIndex: Int?

    var body: some View {
        ForEach(Array(filters.enumerated()), id: \.offset) { index, _ in
            HStack(spacing: 12) {
                Image(systemName: "text.magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Wort", text: binding(at: index))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focusedIndex, equals: index)

                Button {
                    remove(at: index)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Wortfilter entfernen")
            }
        }

        Button(action: add) {
            Label("Wortfilter", systemImage: "plus.circle.fill")
        }
        .buttonStyle(.borderless)
    }

    private func binding(at index: Int) -> Binding<String> {
        Binding(
            get: { filters.indices.contains(index) ? filters[index] : "" },
            set: { newValue in
                guard filters.indices.contains(index) else { return }
                filters[index] = newValue
            }
        )
    }

    // Der neue Eintrag bekommt den Fokus: sonst tippt man auf "+" und muss danach noch einmal in
    // das leere Feld tippen.
    private func add() {
        withAnimation(.easeInOut(duration: 0.2)) {
            filters.append("")
        }
        focusedIndex = filters.count - 1
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func remove(at index: Int) {
        guard filters.indices.contains(index) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            filters.remove(at: index)
        }
    }
}


// Kein Eingabefeld: hier wird ausgewaehlt, nicht erfunden. Ein Tag, den keine Buchung traegt,
// waere ein Filter, der nie etwas zaehlt.
private struct FinanceTagFilterSection: View {
    @Binding var selected: [String]
    let available: [String]
    let accent: Color

    var body: some View {
        Section {
            if available.isEmpty {
                Text("Noch keine Tags vergeben. Sie entstehen beim Erfassen einer Buchung.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                FinanceTagFlow(spacing: 6) {
                    ForEach(available, id: \.self) { tag in
                        let isSelected = selected.contains { FinanceTagList.matches($0, tag) }

                        Button {
                            selected = isSelected
                                ? FinanceTagList.removing(tag, from: selected)
                                : FinanceTagList.adding(tag, to: selected)
                        } label: {
                            Text(tag)
                                .font(.subheadline)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    isSelected ? accent.opacity(0.16) : Color.secondary.opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? accent : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Tags")
        } footer: {
            Text("Zusätzlich zählt jede Buchung, die einen dieser Tags trägt. Anders als beim Wortfilter zählt der ganze Tag – „Auto“ nimmt „Autobahn“ nicht mit.")
        }
    }
}
