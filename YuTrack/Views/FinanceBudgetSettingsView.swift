import SwiftData
import SwiftUI

struct FinanceBudgetSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FinanceBudget.sortOrder) private var budgets: [FinanceBudget]

    @State private var showingNewBudget = false
    @State private var editingBudget: FinanceBudget?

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
                Section {
                    ForEach(budgets) { budget in
                        Button {
                            editingBudget = budget
                        } label: {
                            FinanceBudgetSummaryRow(budget: budget)
                        }
                        .buttonStyle(.plain)
                    }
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
        .sheet(isPresented: $showingNewBudget) {
            FinanceBudgetEditorView()
        }
        .sheet(item: $editingBudget) { budget in
            FinanceBudgetEditorView(budget: budget)
        }
    }

    private func deleteBudgets(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(budgets[index])
        }
        try? modelContext.save()
    }
}

private struct FinanceBudgetSummaryRow: View {
    let budget: FinanceBudget

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(budget.name)
                .font(.body)

            if !budget.limits.isEmpty {
                Text(budget.limits.map(amountText).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !budget.categoryNames.isEmpty {
                Text(budget.categoryNames.joined(separator: ", "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func amountText(_ limit: FinanceBudgetLimit) -> String {
        "\(limit.amount.formatted(.currency(code: "EUR"))) \(limit.period.title.lowercased())"
    }
}
