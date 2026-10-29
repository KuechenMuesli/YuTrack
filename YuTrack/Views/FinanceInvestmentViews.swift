import SwiftData
import SwiftUI
import UIKit

nonisolated enum FinanceInvestmentDestination: Hashable {
    case overview
}

enum FinancePlanRecurrencePreset: String, CaseIterable, Identifiable {
    case monthly
    case weekly
    case yearly
    case daily
    case custom

    var id: Self { self }

    var title: String {
        switch self {
        case .daily: String(localized: "Täglich")
        case .weekly: String(localized: "Wöchentlich")
        case .monthly: String(localized: "Monatlich")
        case .yearly: String(localized: "Jährlich")
        case .custom: String(localized: "Eigene Regel")
        }
    }

    init(intervalValue: Int, intervalUnit: RecurringTransactionIntervalUnit) {
        if intervalValue == 1 {
            switch intervalUnit {
            case .day: self = .daily
            case .week: self = .weekly
            case .month: self = .monthly
            case .year: self = .yearly
            }
        } else {
            self = .custom
        }
    }

    func resolved(
        customValue: Int,
        customUnit: RecurringTransactionIntervalUnit
    ) -> (value: Int, unit: RecurringTransactionIntervalUnit) {
        switch self {
        case .daily: (1, .day)
        case .weekly: (1, .week)
        case .monthly: (1, .month)
        case .yearly: (1, .year)
        case .custom: (max(1, customValue), customUnit)
        }
    }
}

struct FinancePlanIntervalControls: View {
    @Binding var preset: FinancePlanRecurrencePreset
    @Binding var customValue: Int
    @Binding var customUnit: RecurringTransactionIntervalUnit

    var body: some View {
        Picker("Wiederholung", selection: $preset) {
            ForEach(FinancePlanRecurrencePreset.allCases) { option in
                Text(option.title).tag(option)
            }
        }

        if preset == .custom {
            HStack(spacing: 12) {
                Text("Alle")
                    .foregroundStyle(.secondary)

                Stepper(value: $customValue, in: 1...999) {
                    Text("\(customValue)")
                        .font(.body.monospacedDigit())
                        .frame(minWidth: 32, alignment: .trailing)
                }

                Picker("", selection: $customUnit) {
                    ForEach(RecurringTransactionIntervalUnit.allCases) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 120)
            }
        }
    }
}

struct FinanceRecurringPlanRow: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    @Bindable var plan: FinanceRecurringPlan
    let fallbackName: String
    let theme: AppTheme
    let onEdit: () -> Void
    let onActiveChanged: () -> Void

    private var nextDate: Date? {
        guard plan.isActive else { return nil }
        return FinanceRecurringPlanService().nextOccurrence(for: plan)
    }

    var body: some View {
        Button(action: onEdit) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plan.displayTitle(fallbackTargetName: fallbackName))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(plan.isActive ? .primary : .secondary)

                    Text(plan.recurrenceDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let nextDate {
                        Text(
                            "Nächste Ausführung: \(nextDate.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))"
                        )
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    } else if !plan.isActive {
                        Text("Pausiert")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    Text(plan.amount, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(plan.isActive ? theme.primaryAccent : .secondary)

                    Toggle("", isOn: $plan.isActive)
                        .labelsHidden()
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onChange(of: plan.isActive) { _, _ in
            onActiveChanged()
        }
    }
}

struct FinanceRecurringPlanEditorSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    let targetKind: FinanceRecurringPlanTargetKind
    let targetID: UUID
    let targetLabel: String
    let plan: FinanceRecurringPlan?

    @State private var cents: Int
    @State private var title: String
    @State private var startDate: Date
    @State private var preset: FinancePlanRecurrencePreset
    @State private var customValue: Int
    @State private var customUnit: RecurringTransactionIntervalUnit
    @State private var isActive: Bool
    @State private var includeInFixedCosts: Bool

    init(
        targetKind: FinanceRecurringPlanTargetKind,
        targetID: UUID,
        targetLabel: String,
        plan: FinanceRecurringPlan? = nil
    ) {
        self.targetKind = targetKind
        self.targetID = targetID
        self.targetLabel = targetLabel
        self.plan = plan

        let initialAmount = plan?.amount ?? 0
        _cents = State(initialValue: max(0, Int((initialAmount * 100).rounded())))
        _title = State(initialValue: plan?.title ?? "")
        _startDate = State(initialValue: plan?.startDate ?? Date())

        let val = plan?.intervalValue ?? 1
        let unit = plan?.intervalUnit ?? .month
        _preset = State(initialValue: FinancePlanRecurrencePreset(intervalValue: val, intervalUnit: unit))
        _customValue = State(initialValue: max(1, val))
        _customUnit = State(initialValue: unit)
        _isActive = State(initialValue: plan?.isActive ?? true)
        _includeInFixedCosts = State(initialValue: !(plan?.excludedFromFixedCosts ?? false))
    }

    private var amount: Double {
        Double(cents) / 100.0
    }

    private var defaultTitlePlaceholder: String {
        targetKind == .investment
            ? String(localized: "Sparplan (optional)")
            : String(localized: "Regelmäßige Einzahlung (optional)")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Text(targetLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    CentAmountInput(cents: $cents, autoFocus: plan == nil)
                        .foregroundStyle(theme.primaryAccent)
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        TextField(defaultTitlePlaceholder, text: $title)

                        DatePicker("Startdatum", selection: $startDate, displayedComponents: .date)

                        FinancePlanIntervalControls(
                            preset: $preset,
                            customValue: $customValue,
                            customUnit: $customUnit
                        )

                        if plan != nil {
                            Toggle("Aktiv", isOn: $isActive)
                        }
                    }

                    Section {
                        Toggle("In Fixkosten reservieren", isOn: $includeInFixedCosts)
                    } footer: {
                        Text("Wenn aktiviert, wird die nächste anstehende Rate vorab im Fixkosten-Spartopf zurückgelegt.")
                    }

                    if plan != nil {
                        Section {
                            DestructiveRowButton(title: "Sparplan löschen", action: deletePlan)
                        }
                    }
                }
            }
            .navigationTitle(plan == nil ? "Neuer Sparplan" : "Sparplan bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(plan == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(cents == 0)
                }
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty
            ? (targetKind == .investment ? String(localized: "Sparplan") : String(localized: "Sparrate"))
            : trimmedTitle
        let interval = preset.resolved(customValue: customValue, customUnit: customUnit)

        if let plan {
            plan.title = resolvedTitle
            plan.amount = amount
            plan.startDate = startDate
            plan.intervalValue = interval.value
            plan.intervalUnit = interval.unit
            plan.isActive = isActive
            plan.excludedFromFixedCosts = !includeInFixedCosts
        } else {
            let created = FinanceRecurringPlan(
                targetKind: targetKind,
                targetID: targetID,
                title: resolvedTitle,
                amount: amount,
                startDate: startDate,
                intervalValue: interval.value,
                intervalUnit: interval.unit,
                isActive: true,
                excludedFromFixedCosts: !includeInFixedCosts
            )
            modelContext.insert(created)
        }

        FinanceRecurringPlanService().materializeDuePlans(in: modelContext)
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }

    private func deletePlan() {
        guard let plan else { return }
        modelContext.delete(plan)
        try? modelContext.save()
        dismiss()
    }
}

struct FinanceInvestmentLink: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let investmentsCount: Int
    let totalInvested: Double

    var body: some View {
        NavigationLink(value: FinanceInvestmentDestination.overview) {
            HStack(spacing: 10) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .foregroundStyle(theme.primaryAccent)

                Text("Investments")

                Spacer(minLength: 8)

                if investmentsCount > 0 {
                    Text("\(totalInvested.formatted(.currency(code: "EUR"))) eingezahlt")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

enum FinanceInvestmentTransferMode: String, CaseIterable, Identifiable {
    case deposit
    case withdraw

    var id: Self { self }

    var title: String {
        switch self {
        case .deposit: String(localized: "Einzahlen")
        case .withdraw: String(localized: "Auszahlen")
        }
    }

    var systemImage: String {
        switch self {
        case .deposit: "arrow.down.circle"
        case .withdraw: "arrow.up.circle"
        }
    }
}

private struct FinanceInvestmentTransferRequest: Identifiable {
    let id = UUID()
    let investment: FinanceInvestment
    let mode: FinanceInvestmentTransferMode
}

struct FinanceInvestmentOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme

    @Query(sort: \FinanceInvestment.sortOrder) private var investments: [FinanceInvestment]
    @Query private var entries: [FinanceInvestmentEntry]
    @Query private var plans: [FinanceRecurringPlan]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var pots: [FinanceSavingsPot]
    @Query private var potTransfers: [FinanceSavingsPotTransfer]
    @Query private var accountStates: [FinanceAccountState]
    @Query(filter: #Predicate<Transaction> { !$0.needsReview }) private var transactions: [Transaction]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]

    @State private var showingNewInvestment = false
    @State private var transferRequest: FinanceInvestmentTransferRequest?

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
            entries: entries.map {
                FinanceInvestmentCalculator.Entry(
                    investmentID: $0.investmentID,
                    amount: $0.amount
                )
            }
        )
    }

    private var balanceSummary: FinanceAccountBalanceCalculator.Summary {
        let planTemplates = plans.compactMap { $0.fixedCostsTemplate(savingsPots: pots, investments: investments) }
        let allTemplates = recurringTransactions.map(\.fixedCostsTemplate) + planTemplates
        var bookedKeys = transactions.futureBookedRecurringOccurrenceKeys()
        bookedKeys.formUnion(potTransfers.futureBookedPlanOccurrenceKeys())
        bookedKeys.formUnion(entries.futureBookedPlanOccurrenceKeys())

        let fixedCostsReserved = FinanceFixedCostsCalculator.calculate(
            templates: allTemplates,
            configuration: accountStates.first?.fixedCostsConfiguration ?? .init(),
            bookedOccurrenceKeys: bookedKeys
        ).totalReserved

        return FinanceAccountBalanceCalculator.summary(
            balanceOffset: accountStates.first?.balanceOffset ?? 0,
            pots: pots.map {
                FinanceAccountBalanceCalculator.Pot(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    baseAmount: $0.baseAmount,
                    sortOrder: $0.sortOrder
                )
            },
            bookings: transactions.map {
                FinanceAccountBalanceCalculator.Booking(
                    amount: $0.amount,
                    savingsPotID: $0.savingsPotID
                )
            },
            potTransfers: potTransfers.map {
                FinanceAccountBalanceCalculator.PotTransfer(
                    potID: $0.potID,
                    amount: $0.amount
                )
            },
            fixedCostsReserved: fixedCostsReserved,
            investmentNetOutflow: investmentSummary.bankNetOutflow
        )
    }

    private var activePlanCountsByInvestmentID: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for plan in plans where plan.isActive && plan.targetKind == .investment {
            counts[plan.targetID, default: 0] += 1
        }
        return counts
    }

    var body: some View {
        let invSummary = investmentSummary
        let balSummary = balanceSummary
        let planCounts = activePlanCountsByInvestmentID

        List {
            Section {
                FinanceInvestmentOverviewHeaderCard(
                    totalInvested: invSummary.totalNetInvested,
                    realBalance: balSummary.realBalance,
                    actualBalance: balSummary.actualBalance,
                    theme: theme
                )
            } header: {
                Text("Übersicht")
            } footer: {
                Text("Hier steht dein insgesamt eingezahltes Geld – unabhängig vom aktuellen Kurswert. Einzahlungen reduzieren Kontostand und „Verfügbar“, zählen aber nicht als Ausgabe.")
            }

            if investments.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Keine Investments",
                        systemImage: "chart.line.uptrend.xyaxis",
                        description: Text("Lege Investments wie „ETF-Depot“ oder „Krypto“ an, um einmalige oder monatliche Einzahlungen festzuhalten, ohne sie als Ausgabe zu verbuchen.")
                    )
                }
            } else {
                Section("Investments") {
                    ForEach(investments) { investment in
                        FinanceInvestmentOverviewRow(
                            investment: investment,
                            netInvested: invSummary.netInvested(forInvestmentID: investment.id),
                            activePlansCount: planCounts[investment.id, default: 0],
                            theme: theme,
                            onDeposit: {
                                transferRequest = FinanceInvestmentTransferRequest(
                                    investment: investment,
                                    mode: .deposit
                                )
                            },
                            onWithdraw: {
                                transferRequest = FinanceInvestmentTransferRequest(
                                    investment: investment,
                                    mode: .withdraw
                                )
                            }
                        )
                    }
                    .onMove(perform: moveInvestments)
                    .onDelete(perform: deleteInvestments)
                }
            }

            Section {
                Button {
                    showingNewInvestment = true
                } label: {
                    Label("Investment hinzufügen", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Investments")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: FinanceInvestment.self) { investment in
            FinanceInvestmentDetailView(investment: investment)
        }
        .sheet(isPresented: $showingNewInvestment) {
            FinanceInvestmentEditorView(investment: nil)
        }
        .sheet(item: $transferRequest) { request in
            FinanceInvestmentTransferSheet(
                investment: request.investment,
                initialMode: request.mode,
                currentInvested: invSummary.netInvested(forInvestmentID: request.investment.id),
                balanceSummary: balSummary
            )
        }
        .onAppear {
            if FinanceRecurringPlanService().materializeDuePlans(in: modelContext) {
                try? modelContext.save()
            }
        }
    }

    private func moveInvestments(from source: IndexSet, to destination: Int) {
        var ordered = investments
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, item) in ordered.enumerated() where item.sortOrder != index {
            item.sortOrder = index
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
    }

    private func deleteInvestments(at offsets: IndexSet) {
        for index in offsets where investments.indices.contains(index) {
            FinanceInvestmentCleaner.delete(investments[index], in: modelContext)
        }
        try? modelContext.save()
    }
}

private struct FinanceInvestmentOverviewHeaderCard: View {
    let totalInvested: Double
    let realBalance: Double
    let actualBalance: Double
    let theme: AppTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Insgesamt eingezahlt")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(totalInvested, format: .currency(code: "EUR"))
                    .font(.title.weight(.bold))
                    .monospacedDigit()
            }

            Divider()

            HStack {
                Text("Verfügbar")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(realBalance, format: .currency(code: "EUR"))
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(realBalance < 0 ? theme.expenseColor : .primary)
            }
            .font(.subheadline)

            HStack {
                Text("Kontostand")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(actualBalance, format: .currency(code: "EUR"))
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

private struct FinanceInvestmentOverviewRow: View {
    let investment: FinanceInvestment
    let netInvested: Double
    let activePlansCount: Int
    let theme: AppTheme
    let onDeposit: () -> Void
    let onWithdraw: () -> Void

    var body: some View {
        NavigationLink(value: investment) {
            HStack(spacing: 12) {
                Text(investment.emoji.isEmpty ? "📈" : investment.emoji)
                    .font(.title2)
                    .frame(width: 40, height: 40)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(investment.name)
                        .font(.headline)

                    HStack(spacing: 4) {
                        Text("\(netInvested.formatted(.currency(code: "EUR"))) eingezahlt")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        if activePlansCount > 0 {
                            Text("· Sparplan")
                                .font(.caption)
                                .foregroundStyle(theme.primaryAccent)
                        }
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button(action: onWithdraw) {
                        Image(systemName: "arrow.up.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Auszahlen")

                    Button(action: onDeposit) {
                        Image(systemName: "arrow.down.circle")
                            .font(.title3)
                            .foregroundStyle(theme.primaryAccent)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Einzahlen")
                }
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .leading) {
            Button(action: onDeposit) {
                Label("Einzahlen", systemImage: "arrow.down.circle")
            }
            .tint(theme.primaryAccent)

            Button(action: onWithdraw) {
                Label("Auszahlen", systemImage: "arrow.up.circle")
            }
            .tint(.secondary)
        }
    }
}

struct FinanceInvestmentDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    @Bindable var investment: FinanceInvestment

    @Query(sort: \FinanceInvestment.sortOrder) private var allInvestments: [FinanceInvestment]
    @Query(sort: \FinanceInvestmentEntry.date, order: .reverse) private var allEntries: [FinanceInvestmentEntry]
    @Query(sort: \FinanceRecurringPlan.createdAt, order: .reverse) private var allPlans: [FinanceRecurringPlan]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var pots: [FinanceSavingsPot]
    @Query private var potTransfers: [FinanceSavingsPotTransfer]
    @Query private var accountStates: [FinanceAccountState]
    @Query(filter: #Predicate<Transaction> { !$0.needsReview }) private var transactions: [Transaction]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]

    @State private var showingEditor = false
    @State private var showingNewPlan = false
    @State private var editingPlan: FinanceRecurringPlan?
    @State private var editingEntry: FinanceInvestmentEntry?
    @State private var transferMode: FinanceInvestmentTransferMode?

    private var investmentSummary: FinanceInvestmentCalculator.Summary {
        FinanceInvestmentCalculator.summary(
            investments: allInvestments.map {
                FinanceInvestmentCalculator.Investment(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    initialInvestedAmount: $0.initialInvestedAmount,
                    sortOrder: $0.sortOrder
                )
            },
            entries: allEntries.map {
                FinanceInvestmentCalculator.Entry(
                    investmentID: $0.investmentID,
                    amount: $0.amount
                )
            }
        )
    }

    private var balanceSummary: FinanceAccountBalanceCalculator.Summary {
        let planTemplates = allPlans.compactMap { $0.fixedCostsTemplate(savingsPots: pots, investments: allInvestments) }
        let allTemplates = recurringTransactions.map(\.fixedCostsTemplate) + planTemplates
        var bookedKeys = transactions.futureBookedRecurringOccurrenceKeys()
        bookedKeys.formUnion(potTransfers.futureBookedPlanOccurrenceKeys())
        bookedKeys.formUnion(allEntries.futureBookedPlanOccurrenceKeys())

        let fixedCostsReserved = FinanceFixedCostsCalculator.calculate(
            templates: allTemplates,
            configuration: accountStates.first?.fixedCostsConfiguration ?? .init(),
            bookedOccurrenceKeys: bookedKeys
        ).totalReserved

        return FinanceAccountBalanceCalculator.summary(
            balanceOffset: accountStates.first?.balanceOffset ?? 0,
            pots: pots.map {
                FinanceAccountBalanceCalculator.Pot(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    baseAmount: $0.baseAmount,
                    sortOrder: $0.sortOrder
                )
            },
            bookings: transactions.map {
                FinanceAccountBalanceCalculator.Booking(
                    amount: $0.amount,
                    savingsPotID: $0.savingsPotID
                )
            },
            potTransfers: potTransfers.map {
                FinanceAccountBalanceCalculator.PotTransfer(
                    potID: $0.potID,
                    amount: $0.amount
                )
            },
            fixedCostsReserved: fixedCostsReserved,
            investmentNetOutflow: investmentSummary.bankNetOutflow
        )
    }

    private var matchingPlans: [FinanceRecurringPlan] {
        allPlans.filter { $0.targetKind == .investment && $0.targetID == investment.id }
    }

    private var matchingEntries: [FinanceInvestmentEntry] {
        allEntries.filter { $0.investmentID == investment.id }
    }

    var body: some View {
        let invSummary = investmentSummary
        let itemSummary = invSummary.summary(forInvestmentID: investment.id)
        let currentInvested = itemSummary?.netInvested ?? investment.initialInvestedAmount
        let balSummary = balanceSummary
        let plansForInvestment = matchingPlans
        let entriesForInvestment = matchingEntries
        let targetLabel = "\(investment.emoji.isEmpty ? "📈" : investment.emoji) \(investment.name)"

        List {
            Section {
                FinanceInvestmentDetailHeader(
                    investment: investment,
                    netInvested: currentInvested,
                    depositsSum: itemSummary?.depositsSum ?? 0,
                    withdrawalsSum: itemSummary?.withdrawalsSum ?? 0,
                    theme: theme,
                    onDeposit: { transferMode = .deposit },
                    onWithdraw: { transferMode = .withdraw }
                )
            }

            Section("Sparpläne") {
                ForEach(plansForInvestment) { plan in
                    FinanceRecurringPlanRow(
                        plan: plan,
                        fallbackName: investment.name,
                        theme: theme,
                        onEdit: { editingPlan = plan },
                        onActiveChanged: {
                            _ = FinanceRecurringPlanService().materializeDuePlans(in: modelContext)
                            try? modelContext.save()
                        }
                    )
                }
                .onDelete { offsets in
                    for index in offsets where plansForInvestment.indices.contains(index) {
                        modelContext.delete(plansForInvestment[index])
                    }
                    try? modelContext.save()
                }

                Button {
                    showingNewPlan = true
                } label: {
                    Label("Sparplan hinzufügen", systemImage: "repeat")
                }
            }

            if !entriesForInvestment.isEmpty {
                Section {
                    ForEach(entriesForInvestment) { entry in
                        Button {
                            editingEntry = entry
                        } label: {
                            FinanceInvestmentEntryRow(
                                entry: entry,
                                dateDisplayFormat: dateDisplayFormat,
                                theme: theme
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets where entriesForInvestment.indices.contains(index) {
                            modelContext.delete(entriesForInvestment[index])
                        }
                        try? modelContext.save()
                    }
                } header: {
                    HStack {
                        Text("Verlauf")
                        Text("\(entriesForInvestment.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(investment.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingEditor = true
                    } label: {
                        Label("Investment bearbeiten", systemImage: "pencil")
                    }

                    Button(role: .destructive, action: deleteInvestment) {
                        Label("Investment löschen", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            FinanceInvestmentEditorView(investment: investment)
        }
        .sheet(isPresented: $showingNewPlan) {
            FinanceRecurringPlanEditorSheet(
                targetKind: .investment,
                targetID: investment.id,
                targetLabel: targetLabel
            )
        }
        .sheet(item: $editingPlan) { plan in
            FinanceRecurringPlanEditorSheet(
                targetKind: .investment,
                targetID: investment.id,
                targetLabel: targetLabel,
                plan: plan
            )
        }
        .sheet(item: $editingEntry) { entry in
            FinanceInvestmentEntryEditorSheet(entry: entry, investmentLabel: targetLabel)
        }
        .sheet(item: $transferMode) { mode in
            FinanceInvestmentTransferSheet(
                investment: investment,
                initialMode: mode,
                currentInvested: currentInvested,
                balanceSummary: balSummary
            )
        }
    }

    private func deleteInvestment() {
        FinanceInvestmentCleaner.delete(investment, in: modelContext)
        try? modelContext.save()
        dismiss()
    }
}

private struct FinanceInvestmentDetailHeader: View {
    let investment: FinanceInvestment
    let netInvested: Double
    let depositsSum: Double
    let withdrawalsSum: Double
    let theme: AppTheme
    let onDeposit: () -> Void
    let onWithdraw: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(investment.emoji.isEmpty ? "📈" : investment.emoji)
                    .font(.largeTitle)
                    .frame(width: 56, height: 56)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Eingezahlt")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(netInvested, format: .currency(code: "EUR"))
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                }

                Spacer()
            }

            if investment.initialInvestedAmount > 0 || withdrawalsSum > 0 {
                HStack(spacing: 16) {
                    if investment.initialInvestedAmount > 0 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Startwert")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(investment.initialInvestedAmount, format: .currency(code: "EUR"))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Einzahlungen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(depositsSum, format: .currency(code: "EUR"))
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                    }

                    if withdrawalsSum > 0 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Auszahlungen")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(-withdrawalsSum, format: .currency(code: "EUR"))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }

                    Spacer()
                }
            }

            HStack(spacing: 10) {
                Button(action: onDeposit) {
                    Label("Einzahlen", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(theme.primaryAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(theme.primaryAccent)
                }
                .buttonStyle(.plain)

                Button(action: onWithdraw) {
                    Label("Auszahlen", systemImage: "arrow.up.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct FinanceInvestmentEntryRow: View {
    let entry: FinanceInvestmentEntry
    let dateDisplayFormat: DateDisplayFormat
    let theme: AppTheme

    private var isDeposit: Bool {
        entry.amount >= 0
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isDeposit ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                .font(.title3)
                .foregroundStyle(isDeposit ? theme.primaryAccent : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.title.isEmpty ? (isDeposit ? String(localized: "Einzahlung") : String(localized: "Auszahlung")) : entry.title)
                        .font(.subheadline.weight(.medium))

                    if entry.planID != nil {
                        Image(systemName: "repeat")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(entry.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(abs(entry.amount), format: .currency(code: "EUR"))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isDeposit ? .primary : theme.incomeColor)

                Text(isDeposit ? "Eingezahlt" : "Aufs Konto")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct FinanceInvestmentEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    @Query(sort: \FinanceInvestment.sortOrder) private var investments: [FinanceInvestment]

    private let investment: FinanceInvestment?
    var onCreated: ((FinanceInvestment) -> Void)?

    @State private var name: String
    @State private var emoji: String
    @State private var initialCents: Int
    @FocusState private var isNameFocused: Bool

    private static let presets: [(emoji: String, name: String)] = [
        ("📈", String(localized: "ETF-Depot")),
        ("🪙", String(localized: "Krypto")),
        ("📊", String(localized: "Aktien")),
        ("🥇", String(localized: "Edelmetalle"))
    ]

    init(
        investment: FinanceInvestment?,
        onCreated: ((FinanceInvestment) -> Void)? = nil
    ) {
        self.investment = investment
        self.onCreated = onCreated
        _name = State(initialValue: investment?.name ?? "")
        _emoji = State(initialValue: investment?.emoji ?? "📈")
        _initialCents = State(initialValue: max(0, Int(((investment?.initialInvestedAmount ?? 0) * 100).rounded())))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var initialAmount: Double {
        Double(initialCents) / 100.0
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Text("Bereits eingezahlt (Startwert)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    CentAmountInput(
                        cents: $initialCents,
                        autoFocus: false,
                        onNext: { isNameFocused = true }
                    )
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section("Investment") {
                        HStack(spacing: 12) {
                            EmojiKeyboardButton(emoji: $emoji)

                            TextField("Name (z. B. ETF-Depot, Krypto)", text: $name)
                                .focused($isNameFocused)
                        }
                        .padding(.vertical, 4)

                        if investment == nil {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Self.presets, id: \.name) { preset in
                                        Button {
                                            emoji = preset.emoji
                                            name = preset.name
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                        } label: {
                                            Text("\(preset.emoji) \(preset.name)")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    trimmedName == preset.name
                                                        ? theme.primaryAccent.opacity(0.16)
                                                        : Color.secondary.opacity(0.12),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(trimmedName == preset.name ? theme.primaryAccent : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Section {
                    } footer: {
                        Text("Der Startwert ist für Geld gedacht, das bereits vor deinem Tracking investiert war – er zieht nichts von deinem aktuellen Kontostand ab. Neue Zahlungen buchst du über „Einzahlen“ oder als Sparplan.")
                    }

                    if investment != nil {
                        Section {
                            DestructiveRowButton(title: "Investment löschen", action: deleteInvestment)
                        }
                    }
                }
            }
            .navigationTitle(investment == nil ? "Neues Investment" : "Investment bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(investment == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(!canSave)
                }
            }
            .onAppear {
                if investment == nil {
                    isNameFocused = true
                }
            }
        }
    }

    private func save() {
        if let investment {
            investment.name = trimmedName
            investment.emoji = emoji
            investment.initialInvestedAmount = initialAmount
        } else {
            let nextSortOrder = (investments.map(\.sortOrder).max() ?? -1) + 1
            let created = FinanceInvestment(
                name: trimmedName,
                emoji: emoji,
                initialInvestedAmount: initialAmount,
                sortOrder: nextSortOrder
            )
            modelContext.insert(created)
            onCreated?(created)
        }

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }

    private func deleteInvestment() {
        guard let investment else { return }
        FinanceInvestmentCleaner.delete(investment, in: modelContext)
        try? modelContext.save()
        dismiss()
    }
}

struct FinanceInvestmentTransferSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let investment: FinanceInvestment
    let currentInvested: Double
    let balanceSummary: FinanceAccountBalanceCalculator.Summary

    @State private var mode: FinanceInvestmentTransferMode
    @State private var cents: Int = 0
    @State private var title: String = ""
    @State private var date: Date = Date()
    @State private var notes: String = ""
    @State private var isRecurring: Bool = false
    @State private var preset: FinancePlanRecurrencePreset = .monthly
    @State private var customValue: Int = 1
    @State private var customUnit: RecurringTransactionIntervalUnit = .month
    @State private var includeInFixedCosts: Bool = true

    init(
        investment: FinanceInvestment,
        initialMode: FinanceInvestmentTransferMode,
        currentInvested: Double,
        balanceSummary: FinanceAccountBalanceCalculator.Summary
    ) {
        self.investment = investment
        self.currentInvested = currentInvested
        self.balanceSummary = balanceSummary
        _mode = State(initialValue: initialMode)
    }

    private var transferAmount: Double {
        Double(cents) / 100.0
    }

    private var executesImmediately: Bool {
        if mode == .withdraw || !isRecurring {
            return true
        }
        let calendar = Calendar.current
        return calendar.startOfDay(for: date) <= calendar.startOfDay(for: Date())
    }

    private var immediateBankDelta: Double {
        guard executesImmediately else { return 0 }
        return mode == .deposit ? -transferAmount : transferAmount
    }

    private var projectedInvested: Double {
        guard executesImmediately else { return currentInvested }
        let delta = mode == .deposit ? transferAmount : -transferAmount
        return max(0, currentInvested + delta)
    }

    private var projectedActualBalance: Double {
        balanceSummary.actualBalance + immediateBankDelta
    }

    private var projectedRealBalance: Double {
        if executesImmediately {
            return balanceSummary.realBalance + immediateBankDelta
        }
        return balanceSummary.realBalance
    }

    var body: some View {
        let label = "\(investment.emoji.isEmpty ? "📈" : investment.emoji) \(investment.name)"

        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    Picker("Aktion", selection: $mode) {
                        ForEach(FinanceInvestmentTransferMode.allCases) { option in
                            Label(option.title, systemImage: option.systemImage)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)

                    CentAmountInput(cents: $cents, autoFocus: true)
                        .foregroundStyle(mode == .deposit ? theme.primaryAccent : theme.incomeColor)
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        TextField(
                            mode == .deposit ? "Beschreibung (z. B. MSCI World)" : "Beschreibung (optional)",
                            text: $title
                        )

                        DatePicker(
                            mode == .deposit && isRecurring ? "Startdatum" : "Datum",
                            selection: $date,
                            displayedComponents: .date
                        )

                        TextField("Notizen", text: $notes, axis: .vertical)
                            .lineLimit(1...3)
                    }

                    if mode == .deposit {
                        Section {
                            Toggle("Wiederkehrend (Sparplan)", isOn: $isRecurring.animation())

                            if isRecurring {
                                FinancePlanIntervalControls(
                                    preset: $preset,
                                    customValue: $customValue,
                                    customUnit: $customUnit
                                )

                                Toggle("In Fixkosten reservieren", isOn: $includeInFixedCosts)
                            }
                        }
                    }

                    Section {
                        HStack {
                            Text("\(label) (eingezahlt)")
                            Spacer()
                            Text(projectedInvested, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }

                        HStack {
                            Text("Verfügbar danach")
                            Spacer()
                            Text(projectedRealBalance, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(projectedRealBalance < 0 ? theme.expenseColor : .primary)
                        }

                        HStack {
                            Text("Kontostand danach")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(projectedActualBalance, format: .currency(code: "EUR"))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Vorschau")
                    } footer: {
                        if !executesImmediately {
                            Text(
                                "Die erste Ausführung findet am \(date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))) statt. Bis dahin bleibt dein Kontostand unverändert."
                            )
                        } else if mode == .deposit {
                            Text("Das Geld verlässt dein Konto ins Investment: Kontostand und „Verfügbar“ sinken, ohne dass eine Ausgabe verbucht wird.")
                        } else {
                            Text("Die Auszahlung fließt zurück auf dein Konto: Kontostand und „Verfügbar“ steigen.")
                        }
                    }
                }
            }
            .navigationTitle(label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(cents == 0)
                }
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        if mode == .deposit && isRecurring {
            let resolvedTitle = trimmedTitle.isEmpty ? String(localized: "Sparplan") : trimmedTitle
            let interval = preset.resolved(customValue: customValue, customUnit: customUnit)
            let plan = FinanceRecurringPlan(
                targetKind: .investment,
                targetID: investment.id,
                title: resolvedTitle,
                amount: transferAmount,
                startDate: date,
                intervalValue: interval.value,
                intervalUnit: interval.unit,
                isActive: true,
                excludedFromFixedCosts: !includeInFixedCosts
            )
            modelContext.insert(plan)
            FinanceRecurringPlanService().materializeDuePlans(in: modelContext)
        } else {
            let resolvedTitle = trimmedTitle.isEmpty
                ? (mode == .deposit ? String(localized: "Einzahlung") : String(localized: "Auszahlung"))
                : trimmedTitle
            let signedAmount = mode == .deposit ? transferAmount : -transferAmount
            let entry = FinanceInvestmentEntry(
                investmentID: investment.id,
                title: resolvedTitle,
                amount: signedAmount,
                date: date,
                notes: trimmedNotes
            )
            modelContext.insert(entry)
        }

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }
}

struct FinanceInvestmentEntryEditorSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    let entry: FinanceInvestmentEntry
    let investmentLabel: String

    @State private var mode: FinanceInvestmentTransferMode
    @State private var cents: Int
    @State private var title: String
    @State private var date: Date
    @State private var notes: String

    init(entry: FinanceInvestmentEntry, investmentLabel: String) {
        self.entry = entry
        self.investmentLabel = investmentLabel
        _mode = State(initialValue: entry.amount >= 0 ? .deposit : .withdraw)
        _cents = State(initialValue: max(0, Int((abs(entry.amount) * 100).rounded())))
        _title = State(initialValue: entry.title)
        _date = State(initialValue: entry.date)
        _notes = State(initialValue: entry.notes)
    }

    private var amount: Double {
        let val = Double(cents) / 100.0
        return mode == .deposit ? val : -val
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    Picker("Aktion", selection: $mode) {
                        ForEach(FinanceInvestmentTransferMode.allCases) { option in
                            Label(option.title, systemImage: option.systemImage)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)

                    CentAmountInput(cents: $cents, autoFocus: false)
                        .foregroundStyle(mode == .deposit ? theme.primaryAccent : theme.incomeColor)
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        TextField("Beschreibung", text: $title)
                        DatePicker("Datum", selection: $date, displayedComponents: .date)
                        TextField("Notizen", text: $notes, axis: .vertical)
                            .lineLimit(1...3)
                    }

                    Section {
                        DestructiveRowButton(title: "Eintrag löschen", action: deleteEntry)
                    }
                }
            }
            .navigationTitle(investmentLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(cents == 0)
                }
            }
        }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.title = trimmed.isEmpty
            ? (mode == .deposit ? String(localized: "Einzahlung") : String(localized: "Auszahlung"))
            : trimmed
        entry.amount = amount
        entry.date = date
        entry.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        try? modelContext.save()
        dismiss()
    }

    private func deleteEntry() {
        modelContext.delete(entry)
        try? modelContext.save()
        dismiss()
    }
}

@MainActor
enum FinanceInvestmentCleaner {
    static func delete(_ investment: FinanceInvestment, in modelContext: ModelContext) {
        let targetID = investment.id
        let entryDescriptor = FetchDescriptor<FinanceInvestmentEntry>(
            predicate: #Predicate<FinanceInvestmentEntry> { $0.investmentID == targetID }
        )
        for entry in (try? modelContext.fetch(entryDescriptor)) ?? [] {
            modelContext.delete(entry)
        }

        let investmentKind = FinanceRecurringPlanTargetKind.investment.rawValue
        let planDescriptor = FetchDescriptor<FinanceRecurringPlan>(
            predicate: #Predicate<FinanceRecurringPlan> {
                $0.targetKindRaw == investmentKind && $0.targetID == targetID
            }
        )
        for plan in (try? modelContext.fetch(planDescriptor)) ?? [] {
            modelContext.delete(plan)
        }

        modelContext.delete(investment)
    }
}
