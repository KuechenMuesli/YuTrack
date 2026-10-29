import SwiftData
import SwiftUI
import UIKit

nonisolated enum FinanceFixedCostsDestination: Hashable {
    case detail
}

struct FinanceFixedCostsOverviewRow: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let result: FinanceFixedCostsCalculator.Result
    let theme: AppTheme

    private var subtitle: String {
        guard result.isEnabled else {
            return String(localized: "Deaktiviert")
        }

        let count = result.items.count
        let countText = count == 1
            ? String(localized: "1 Position")
            : String(localized: "\(count) Positionen")

        if result.windowEnd > result.today {
            let formattedEnd = result.windowEnd.formatted(
                DateDisplay.styled(.dateTime.day().month(), format: dateDisplayFormat)
            )
            if count == 0 {
                return String(localized: "Bis \(formattedEnd) · Keine offenen")
            }
            return String(localized: "Bis \(formattedEnd) · \(countText)")
        }

        if count == 0 {
            return String(localized: "Keine offenen Abbuchungen")
        }
        return countText
    }

    var body: some View {
        NavigationLink(value: FinanceFixedCostsDestination.detail) {
            HStack(spacing: 12) {
                Text("📅")
                    .font(.title2)
                    .frame(width: 40, height: 40)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Fixkosten")
                        .font(.headline)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if result.isEnabled {
                    Text(result.totalReserved, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(result.totalReserved > 0 ? .primary : .secondary)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct FinanceFixedCostsDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    @Query private var accountStates: [FinanceAccountState]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]
    @Query(sort: \FinanceRecurringPlan.createdAt, order: .reverse) private var recurringPlans: [FinanceRecurringPlan]
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var savingsPots: [FinanceSavingsPot]
    @Query(sort: \FinanceInvestment.sortOrder) private var investments: [FinanceInvestment]
    @Query(filter: #Predicate<Transaction> { !$0.needsReview && $0.recurrenceID != nil }) private var recurringBookings: [Transaction]
    @Query(filter: #Predicate<FinanceSavingsPotTransfer> { $0.planID != nil }) private var planPotTransfers: [FinanceSavingsPotTransfer]
    @Query(filter: #Predicate<FinanceInvestmentEntry> { $0.planID != nil }) private var planInvestmentEntries: [FinanceInvestmentEntry]

    private var configuration: FinanceFixedCostsCalculator.Configuration {
        accountStates.first?.fixedCostsConfiguration ?? .init()
    }

    private var activeIncomes: [RecurringTransaction] {
        recurringTransactions
            .filter { $0.isActive && $0.amount > 0 && $0.intervalValue > 0 }
            .sorted { lhs, rhs in
                if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    private var activeExpenses: [RecurringTransaction] {
        recurringTransactions
            .filter { $0.isActive && $0.amount < 0 && $0.intervalValue > 0 }
            .sorted { lhs, rhs in
                let lhsAbs = abs(lhs.amount)
                let rhsAbs = abs(rhs.amount)
                if lhsAbs != rhsAbs { return lhsAbs > rhsAbs }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    private var categoryEmojis: [String: String] {
        Dictionary(
            categories.map { ($0.name, $0.emoji) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var potLabels: [UUID: String] {
        Dictionary(
            savingsPots.map { ($0.id, "\($0.emoji.isEmpty ? "🐷" : $0.emoji) \($0.name)") },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var investmentLabels: [UUID: String] {
        Dictionary(
            investments.map { ($0.id, "\($0.emoji.isEmpty ? "📈" : $0.emoji) \($0.name)") },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var activePlansWithTargets: [(plan: FinanceRecurringPlan, targetLabel: String, emoji: String)] {
        recurringPlans
            .filter { $0.isActive && $0.amount > 0 && $0.intervalValue > 0 }
            .compactMap { plan in
                switch plan.targetKind {
                case .savingsPot:
                    guard let pot = savingsPots.first(where: { $0.id == plan.targetID }) else { return nil }
                    let emoji = pot.emoji.isEmpty ? "🐷" : pot.emoji
                    return (plan, "\(emoji) \(pot.name)", emoji)
                case .investment:
                    guard let inv = investments.first(where: { $0.id == plan.targetID }) else { return nil }
                    let emoji = inv.emoji.isEmpty ? "📈" : inv.emoji
                    return (plan, "\(emoji) \(inv.name)", emoji)
                }
            }
            .sorted { lhs, rhs in
                if lhs.plan.amount != rhs.plan.amount { return lhs.plan.amount > rhs.plan.amount }
                return lhs.targetLabel.localizedStandardCompare(rhs.targetLabel) == .orderedAscending
            }
    }

    private var calculationResult: FinanceFixedCostsCalculator.Result {
        let planTemplates = recurringPlans.compactMap {
            $0.fixedCostsTemplate(savingsPots: savingsPots, investments: investments)
        }
        var bookedKeys = recurringBookings.futureBookedRecurringOccurrenceKeys()
        bookedKeys.formUnion(planPotTransfers.futureBookedPlanOccurrenceKeys())
        bookedKeys.formUnion(planInvestmentEntries.futureBookedPlanOccurrenceKeys())

        return FinanceFixedCostsCalculator.calculate(
            templates: recurringTransactions.map(\.fixedCostsTemplate) + planTemplates,
            configuration: configuration,
            bookedOccurrenceKeys: bookedKeys
        )
    }

    private func resolvedEmoji(
        for item: FinanceFixedCostsCalculator.ReservedItem,
        categoryEmojis: [String: String]
    ) -> String {
        switch item.sourceKind {
        case .recurringTransaction:
            return categoryEmojis[item.category] ?? "💸"
        case .savingsPotPlan(_, let potEmoji):
            return potEmoji
        case .investmentPlan(_, let investmentEmoji):
            return investmentEmoji
        }
    }

    var body: some View {
        let currentConfig = configuration
        let result = calculationResult
        let emojis = categoryEmojis
        let pots = potLabels
        let planItems = activePlansWithTargets

        List {
            Section {
                FinanceFixedCostsDetailHeaderCard(
                    result: result,
                    dateDisplayFormat: dateDisplayFormat,
                    theme: theme
                )
            }

            FinanceFixedCostsSettingsSection(
                configuration: currentConfig,
                activeIncomes: activeIncomes,
                onUpdate: updateConfiguration
            )

            if currentConfig.isEnabled {
                Section {
                    if result.items.isEmpty {
                        Text("Keine offenen Abbuchungen in diesem Zeitraum.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(result.items) { item in
                            FinanceFixedCostsReservedItemRow(
                                item: item,
                                emoji: resolvedEmoji(for: item, categoryEmojis: emojis),
                                dateDisplayFormat: dateDisplayFormat
                            )
                        }
                    }
                } header: {
                    HStack {
                        Text("Im Zeitraum reserviert")
                        if !result.items.isEmpty {
                            Text("\(result.items.count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                if activeExpenses.isEmpty {
                    Text("Lege wiederkehrende Ausgaben wie Miete, Abos oder Versicherungen an, damit sie hier automatisch berücksichtigt werden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activeExpenses) { expense in
                        FinanceFixedCostsTemplateRow(
                            template: expense,
                            emoji: emojis[expense.category] ?? "💸",
                            assignedPotLabel: expense.savingsPotID.flatMap { pots[$0] },
                            theme: theme,
                            onToggleInclusion: { toggleTemplateExclusion(expense) }
                        )
                    }
                }
            } header: {
                Text("Wiederkehrende Ausgaben")
            } footer: {
                if !activeExpenses.isEmpty {
                    Text("Einzelne wiederkehrende Ausgaben lassen sich hier von den Fixkosten ausschließen. Vorlagen mit eigenem Spartopf werden automatisch nicht doppelt gezählt.")
                }
            }

            if !planItems.isEmpty {
                Section {
                    ForEach(planItems, id: \.plan.id) { entry in
                        FinanceFixedCostsPlanRow(
                            plan: entry.plan,
                            targetLabel: entry.targetLabel,
                            emoji: entry.emoji,
                            theme: theme,
                            onToggleInclusion: { togglePlanExclusion(entry.plan) }
                        )
                    }
                } header: {
                    Text("Sparpläne")
                } footer: {
                    Text("Wiederkehrende Einzahlungen in Spartöpfe und Investments können hier einzeln für die Fixkosten-Reservierung an- oder abgewählt werden.")
                }
            }
        }
        .navigationTitle("Fixkosten")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func updateConfiguration(
        _ mutate: (inout FinanceFixedCostsCalculator.Configuration) -> Void
    ) {
        var updated = configuration
        mutate(&updated)

        if let existing = accountStates.first {
            existing.fixedCostsConfiguration = updated
            existing.updatedAt = Date()
        } else {
            let created = FinanceAccountState()
            created.fixedCostsConfiguration = updated
            modelContext.insert(created)
        }

        try? modelContext.save()
    }

    private func toggleTemplateExclusion(_ template: RecurringTransaction) {
        template.excludedFromFixedCosts.toggle()
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func togglePlanExclusion(_ plan: FinanceRecurringPlan) {
        plan.excludedFromFixedCosts.toggle()
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }
}

private struct FinanceFixedCostsDetailHeaderCard: View {
    let result: FinanceFixedCostsCalculator.Result
    let dateDisplayFormat: DateDisplayFormat
    let theme: AppTheme

    private func formatDate(_ date: Date) -> String {
        date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))
    }

    private var anchorDescription: String {
        guard result.isEnabled else {
            return String(localized: "Deaktiviert – wiederkehrende Ausgaben werden aktuell nicht vom verfügbaren Betrag zurückgelegt.")
        }

        switch result.anchor {
        case .income(let title, let date):
            return String(localized: "Reserviert bis vor „\(title)“ am \(formatDate(date))")
        case .cutoffDay(let day, let nextCutoffDate, let usedAsFallback):
            if usedAsFallback {
                return String(localized: "Keine wiederkehrende Einnahme gefunden · Stichtag \(day). (\(formatDate(nextCutoffDate)))")
            }
            return String(localized: "Reserviert bis vor dem \(day). (\(formatDate(nextCutoffDate)))")
        case .rollingDays(let days):
            return String(localized: "Nächste \(days) Tage (bis \(formatDate(result.windowEnd)))")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text("📅")
                    .font(.largeTitle)
                    .frame(width: 56, height: 56)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Reserviert")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(result.totalReserved, format: .currency(code: "EUR"))
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(result.isEnabled ? .primary : .secondary)
                }

                Spacer()
            }

            Text(anchorDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private struct FinanceFixedCostsSettingsSection: View {
    let configuration: FinanceFixedCostsCalculator.Configuration
    let activeIncomes: [RecurringTransaction]
    let onUpdate: ((inout FinanceFixedCostsCalculator.Configuration) -> Void) -> Void

    private static let rollingDayPresets = [7, 14, 30, 60, 90]

    private var rollingDayOptions: [Int] {
        if Self.rollingDayPresets.contains(configuration.rollingDays) {
            return Self.rollingDayPresets
        }
        return (Self.rollingDayPresets + [configuration.rollingDays]).sorted()
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { configuration.isEnabled },
            set: { newValue in onUpdate { $0.isEnabled = newValue } }
        )
    }

    private var horizonModeBinding: Binding<FinanceFixedCostsHorizonMode> {
        Binding(
            get: { configuration.horizonMode },
            set: { newValue in onUpdate { $0.horizonMode = newValue } }
        )
    }

    private var cutoffDayBinding: Binding<Int> {
        Binding(
            get: { configuration.cutoffDay },
            set: { newValue in onUpdate { $0.cutoffDay = newValue } }
        )
    }

    private var rollingDaysBinding: Binding<Int> {
        Binding(
            get: { configuration.rollingDays },
            set: { newValue in onUpdate { $0.rollingDays = newValue } }
        )
    }

    private var incomeSelectionRawBinding: Binding<String> {
        Binding(
            get: {
                switch configuration.incomeSelection {
                case .primary, .any:
                    return configuration.incomeSelection.rawValue
                case .specific(let id):
                    if activeIncomes.contains(where: { $0.id == id }) {
                        return id.uuidString
                    }
                    return ""
                }
            },
            set: { newRaw in
                onUpdate { $0.incomeSelection = FinanceFixedCostsIncomeSelection(rawValue: newRaw) }
            }
        )
    }

    private var prorateBinding: Binding<Bool> {
        Binding(
            get: { configuration.prorateLongIntervals },
            set: { newValue in onUpdate { $0.prorateLongIntervals = newValue } }
        )
    }

    private var footerText: String {
        guard configuration.isEnabled else {
            return String(localized: "Wenn aktiviert, werden anstehende Fixkosten automatisch von „Verfügbar“ abgezogen.")
        }

        let baseExplanation: String
        switch configuration.horizonMode {
        case .nextIncome:
            if activeIncomes.isEmpty {
                baseExplanation = String(localized: "Solange keine wiederkehrende Einnahme angelegt ist, gilt der Ersatz-Stichtag. Sobald eine Einnahme wie Gehalt existiert, richtet sich der Zeitraum automatisch danach.")
            } else {
                baseExplanation = String(localized: "Reserviert alle anstehenden Fixkosten bis zum Tag vor deiner nächsten Einnahme. Am Fälligkeitstag sinken Kontostand und Fixkosten gleichzeitig – dein verfügbarer Betrag springt nicht.")
            }
        case .dayOfMonth:
            baseExplanation = String(localized: "Reserviert alle anstehenden Fixkosten bis zum Tag vor dem gewählten Stichtag im Monat.")
        case .rollingDays:
            baseExplanation = String(localized: "Ideal bei unregelmäßigen Einnahmen: reserviert alle Fixkosten, die innerhalb der nächsten Tage fällig werden.")
        }

        if configuration.prorateLongIntervals {
            let prorationNote = String(localized: "Seltene Abbuchungen wie Jahresversicherungen oder Quartalsbeiträge werden monatlich anteilig angespart.")
            return "\(baseExplanation) \(prorationNote)"
        }
        return baseExplanation
    }

    var body: some View {
        Section {
            Toggle("Fixkosten zurücklegen", isOn: enabledBinding)

            if configuration.isEnabled {
                Picker("Zeitraum", selection: horizonModeBinding) {
                    ForEach(FinanceFixedCostsHorizonMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                switch configuration.horizonMode {
                case .nextIncome:
                    if activeIncomes.count >= 2 {
                        Picker("Orientiert an", selection: incomeSelectionRawBinding) {
                            Text("Haupt-Einnahme (automatisch)").tag("")
                            Text("Jede Einnahme").tag("any")
                            ForEach(activeIncomes) { income in
                                Text("\(income.title) (\(income.amount, format: .currency(code: "EUR")))")
                                    .tag(income.id.uuidString)
                            }
                        }
                    } else if let singleIncome = activeIncomes.first {
                        HStack {
                            Text("Orientiert an")
                            Spacer()
                            Text(singleIncome.title)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("Ersatz-Stichtag", selection: cutoffDayBinding) {
                            ForEach(1...31, id: \.self) { day in
                                Text("\(day). des Monats").tag(day)
                            }
                        }
                    }

                case .dayOfMonth:
                    Picker("Stichtag", selection: cutoffDayBinding) {
                        ForEach(1...31, id: \.self) { day in
                            Text("\(day). des Monats").tag(day)
                        }
                    }

                case .rollingDays:
                    Picker("Zeitfenster", selection: rollingDaysBinding) {
                        ForEach(rollingDayOptions, id: \.self) { days in
                            Text("\(days) Tage").tag(days)
                        }
                    }
                }

                Toggle("Quartals- & Jahreskosten anteilig", isOn: prorateBinding)
            }
        } header: {
            Text("Einstellungen")
        } footer: {
            Text(footerText)
        }
    }
}

private struct FinanceFixedCostsReservedItemRow: View {
    let item: FinanceFixedCostsCalculator.ReservedItem
    let emoji: String
    let dateDisplayFormat: DateDisplayFormat

    private var sourceSuffix: String {
        switch item.sourceKind {
        case .recurringTransaction:
            return ""
        case .savingsPotPlan(let potName, _):
            return " · \(potName)"
        case .investmentPlan(let investmentName, _):
            return " · \(investmentName)"
        }
    }

    private var subtitle: String {
        let formattedDate = item.dueDate.formatted(
            DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)
        )
        let base: String
        if item.isProrated {
            let formattedFull = item.fullAmount.formatted(.currency(code: "EUR"))
            if let accrued = item.accruedSteps, let total = item.totalSteps {
                base = String(localized: "Fällig am \(formattedDate) · Anteilig \(accrued)/\(total) von \(formattedFull)")
            } else {
                base = String(localized: "Fällig am \(formattedDate) · Anteilig von \(formattedFull)")
            }
        } else {
            base = String(localized: "Fällig am \(formattedDate)")
        }
        return base + sourceSuffix
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.title3)
                .frame(width: 36, height: 36)
                .background(Color.secondary.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(item.reservedAmount, format: .currency(code: "EUR"))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}

private struct FinanceFixedCostsTemplateRow: View {
    let template: RecurringTransaction
    let emoji: String
    let assignedPotLabel: String?
    let theme: AppTheme
    let onToggleInclusion: () -> Void

    private var isIncluded: Bool {
        assignedPotLabel == nil && !template.excludedFromFixedCosts
    }

    var body: some View {
        if let assignedPotLabel {
            HStack(spacing: 12) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(emoji) \(template.title)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text("\(template.recurrenceDescription) · \(assignedPotLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(abs(template.amount), format: .currency(code: "EUR"))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } else {
            Button(action: onToggleInclusion) {
                HStack(spacing: 12) {
                    Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isIncluded ? theme.primaryAccent : .secondary)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(emoji) \(template.title)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isIncluded ? .primary : .secondary)

                        Text(template.recurrenceDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Text(abs(template.amount), format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(isIncluded ? .primary : .secondary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct FinanceFixedCostsPlanRow: View {
    let plan: FinanceRecurringPlan
    let targetLabel: String
    let emoji: String
    let theme: AppTheme
    let onToggleInclusion: () -> Void

    private var isIncluded: Bool {
        !plan.excludedFromFixedCosts
    }

    var body: some View {
        Button(action: onToggleInclusion) {
            HStack(spacing: 12) {
                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isIncluded ? theme.primaryAccent : .secondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(emoji) \(plan.displayTitle(fallbackTargetName: targetLabel))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isIncluded ? .primary : .secondary)

                    Text("\(plan.recurrenceDescription) · \(targetLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(plan.amount, format: .currency(code: "EUR"))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(isIncluded ? .primary : .secondary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
