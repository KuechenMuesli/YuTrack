import Foundation

// Die Spaltennamen der Finanztabellen -- wie beim Einkauf bleiben sie in diesem Ordner. Jede
// Zeile kodiert ihre leeren Felder von Hand als `null`: Swift laesst `nil` sonst weg, und ein
// Upsert aendert keine Spalte, die er nicht bekommt.
nonisolated struct SupabaseTransactionRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(date, forKey: .date)
        try container.encode(category, forKey: .category)
        try container.encode(notes, forKey: .notes)
        try container.encode(tags, forKey: .tags)
        try container.encode(recurrence_id, forKey: .recurrence_id)
        try container.encode(group_share_id, forKey: .group_share_id)
        try container.encode(savings_pot_id, forKey: .savings_pot_id)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var title: String
    var amount: Double
    var date: Date
    var category: String
    var notes: String
    var tags: String
    var recurrence_id: UUID?
    var group_share_id: UUID?
    var savings_pot_id: UUID?
    var deleted_at: Date?

    init(_ value: RemoteTransaction) {
        id = value.id
        owner_id = value.ownerID
        title = value.title
        amount = value.amount
        date = value.date
        category = value.category
        notes = value.notes
        tags = value.tagsRaw
        recurrence_id = value.recurrenceID
        group_share_id = value.groupShareID
        savings_pot_id = value.savingsPotID
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransaction {
        RemoteTransaction(
            id: id, ownerID: owner_id, title: title, amount: amount, date: date,
            category: category, notes: notes, tagsRaw: tags, recurrenceID: recurrence_id,
            groupShareID: group_share_id, savingsPotID: savings_pot_id,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }

    var updated_at: Date?
}

nonisolated struct SupabaseTransactionCategoryRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(monthly_budget, forKey: .monthly_budget)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String
    var sort_order: Int
    var monthly_budget: Double
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteTransactionCategory) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        emoji = value.emoji
        sort_order = value.sortOrder
        monthly_budget = value.monthlyBudget
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransactionCategory {
        RemoteTransactionCategory(
            id: id, ownerID: owner_id, name: name, emoji: emoji, sortOrder: sort_order,
            monthlyBudget: monthly_budget, updatedAt: updated_at ?? Date.distantPast,
            deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseRecurringRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(category, forKey: .category)
        try container.encode(start_date, forKey: .start_date)
        try container.encode(interval_value, forKey: .interval_value)
        try container.encode(interval_unit, forKey: .interval_unit)
        try container.encode(is_active, forKey: .is_active)
        try container.encode(reminder_lead_times, forKey: .reminder_lead_times)
        try container.encode(tags, forKey: .tags)
        try container.encode(savings_pot_id, forKey: .savings_pot_id)
        try container.encode(excluded_from_fixed_costs ?? false, forKey: .excluded_from_fixed_costs)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var title: String
    var amount: Double
    var category: String
    var start_date: Date
    var interval_value: Int
    var interval_unit: String
    var is_active: Bool
    var reminder_lead_times: String
    var tags: String
    var savings_pot_id: UUID?
    var excluded_from_fixed_costs: Bool?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteRecurringTransaction) {
        id = value.id
        owner_id = value.ownerID
        title = value.title
        amount = value.amount
        category = value.category
        start_date = value.startDate
        interval_value = value.intervalValue
        interval_unit = value.intervalUnit
        is_active = value.isActive
        reminder_lead_times = value.reminderLeadTimes
        tags = value.tags
        savings_pot_id = value.savingsPotID
        excluded_from_fixed_costs = value.excludedFromFixedCosts
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteRecurringTransaction {
        RemoteRecurringTransaction(
            id: id, ownerID: owner_id, title: title, amount: amount, category: category,
            startDate: start_date, intervalValue: interval_value, intervalUnit: interval_unit,
            isActive: is_active, reminderLeadTimes: reminder_lead_times, tags: tags,
            savingsPotID: savings_pot_id, excludedFromFixedCosts: excluded_from_fixed_costs ?? false,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceBudgetRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(category_names, forKey: .category_names)
        try container.encode(title_filters, forKey: .title_filters)
        try container.encode(tag_filters, forKey: .tag_filters)
        try container.encode(limits, forKey: .limits)
        try container.encode(selected_period, forKey: .selected_period)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var sort_order: Int
    var category_names: String
    var title_filters: String
    var tag_filters: String
    var limits: String
    var selected_period: String
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceBudget) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        sort_order = value.sortOrder
        category_names = value.categoryNames
        title_filters = value.titleFilters
        tag_filters = value.tagFilters
        limits = value.limits
        selected_period = value.selectedPeriod
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceBudget {
        RemoteFinanceBudget(
            id: id, ownerID: owner_id, name: name, sortOrder: sort_order,
            categoryNames: category_names, titleFilters: title_filters,
            tagFilters: tag_filters, limits: limits,
            selectedPeriod: selected_period, createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseAttachmentRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(transaction_id, forKey: .transaction_id)
        try container.encode(file_name, forKey: .file_name)
        try container.encode(type_identifier, forKey: .type_identifier)
        try container.encode(storage_path, forKey: .storage_path)
        try container.encode(shared_id, forKey: .shared_id)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var transaction_id: UUID
    var file_name: String
    var type_identifier: String
    var storage_path: String?
    var shared_id: UUID?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteTransactionAttachment) {
        id = value.id
        owner_id = value.ownerID
        transaction_id = value.transactionID
        file_name = value.fileName
        type_identifier = value.typeIdentifier
        storage_path = value.storagePath
        shared_id = value.sharedID
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransactionAttachment {
        RemoteTransactionAttachment(
            id: id, ownerID: owner_id, transactionID: transaction_id, fileName: file_name,
            typeIdentifier: type_identifier, storagePath: storage_path, sharedID: shared_id,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceSavingsPotRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(base_amount, forKey: .base_amount)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String
    var base_amount: Double
    var sort_order: Int
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceSavingsPot) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        emoji = value.emoji
        base_amount = value.baseAmount
        sort_order = value.sortOrder
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceSavingsPot {
        RemoteFinanceSavingsPot(
            id: id, ownerID: owner_id, name: name, emoji: emoji,
            baseAmount: base_amount, sortOrder: sort_order,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceSavingsPotTransferRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(pot_id, forKey: .pot_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(date, forKey: .date)
        try container.encode(notes, forKey: .notes)
        try container.encode(plan_id, forKey: .plan_id)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var pot_id: UUID
    var title: String
    var amount: Double
    var date: Date
    var notes: String
    var plan_id: UUID?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceSavingsPotTransfer) {
        id = value.id
        owner_id = value.ownerID
        pot_id = value.potID
        title = value.title
        amount = value.amount
        date = value.date
        notes = value.notes
        plan_id = value.planID
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceSavingsPotTransfer {
        RemoteFinanceSavingsPotTransfer(
            id: id, ownerID: owner_id, potID: pot_id, title: title,
            amount: amount, date: date, notes: notes, planID: plan_id,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceInvestmentRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(initial_invested_amount, forKey: .initial_invested_amount)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String
    var initial_invested_amount: Double
    var sort_order: Int
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceInvestment) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        emoji = value.emoji
        initial_invested_amount = value.initialInvestedAmount
        sort_order = value.sortOrder
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceInvestment {
        RemoteFinanceInvestment(
            id: id, ownerID: owner_id, name: name, emoji: emoji,
            initialInvestedAmount: initial_invested_amount, sortOrder: sort_order,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceInvestmentEntryRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(investment_id, forKey: .investment_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(date, forKey: .date)
        try container.encode(notes, forKey: .notes)
        try container.encode(plan_id, forKey: .plan_id)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var investment_id: UUID
    var title: String
    var amount: Double
    var date: Date
    var notes: String
    var plan_id: UUID?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceInvestmentEntry) {
        id = value.id
        owner_id = value.ownerID
        investment_id = value.investmentID
        title = value.title
        amount = value.amount
        date = value.date
        notes = value.notes
        plan_id = value.planID
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceInvestmentEntry {
        RemoteFinanceInvestmentEntry(
            id: id, ownerID: owner_id, investmentID: investment_id, title: title,
            amount: amount, date: date, notes: notes, planID: plan_id,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceRecurringPlanRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(target_kind, forKey: .target_kind)
        try container.encode(target_id, forKey: .target_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(start_date, forKey: .start_date)
        try container.encode(interval_value, forKey: .interval_value)
        try container.encode(interval_unit, forKey: .interval_unit)
        try container.encode(is_active, forKey: .is_active)
        try container.encode(excluded_from_fixed_costs, forKey: .excluded_from_fixed_costs)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var target_kind: String
    var target_id: UUID
    var title: String
    var amount: Double
    var start_date: Date
    var interval_value: Int
    var interval_unit: String
    var is_active: Bool
    var excluded_from_fixed_costs: Bool
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceRecurringPlan) {
        id = value.id
        owner_id = value.ownerID
        target_kind = value.targetKind
        target_id = value.targetID
        title = value.title
        amount = value.amount
        start_date = value.startDate
        interval_value = value.intervalValue
        interval_unit = value.intervalUnit
        is_active = value.isActive
        excluded_from_fixed_costs = value.excludedFromFixedCosts
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceRecurringPlan {
        RemoteFinanceRecurringPlan(
            id: id, ownerID: owner_id, targetKind: target_kind, targetID: target_id,
            title: title, amount: amount, startDate: start_date,
            intervalValue: interval_value, intervalUnit: interval_unit,
            isActive: is_active, excludedFromFixedCosts: excluded_from_fixed_costs,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceAccountStateRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(user_id, forKey: .user_id)
        try container.encode(balance_offset, forKey: .balance_offset)
        try container.encode(fixed_costs_enabled, forKey: .fixed_costs_enabled)
        try container.encode(fixed_costs_horizon_mode, forKey: .fixed_costs_horizon_mode)
        try container.encode(fixed_costs_cutoff_day, forKey: .fixed_costs_cutoff_day)
        try container.encode(fixed_costs_rolling_days, forKey: .fixed_costs_rolling_days)
        try container.encode(fixed_costs_prorate_long_intervals, forKey: .fixed_costs_prorate_long_intervals)
        try container.encode(fixed_costs_income_selection, forKey: .fixed_costs_income_selection)
    }

    var user_id: UUID
    var balance_offset: Double
    var fixed_costs_enabled: Bool
    var fixed_costs_horizon_mode: String
    var fixed_costs_cutoff_day: Int
    var fixed_costs_rolling_days: Int
    var fixed_costs_prorate_long_intervals: Bool
    var fixed_costs_income_selection: String
    var updated_at: Date?

    init(_ value: RemoteFinanceAccountState) {
        user_id = value.ownerID
        balance_offset = value.balanceOffset
        fixed_costs_enabled = value.fixedCostsEnabled
        fixed_costs_horizon_mode = value.fixedCostsHorizonMode
        fixed_costs_cutoff_day = value.fixedCostsCutoffDay
        fixed_costs_rolling_days = value.fixedCostsRollingDays
        fixed_costs_prorate_long_intervals = value.fixedCostsProrateLongIntervals
        fixed_costs_income_selection = value.fixedCostsIncomeSelection
        updated_at = nil
    }

    var remote: RemoteFinanceAccountState {
        RemoteFinanceAccountState(
            ownerID: user_id,
            balanceOffset: balance_offset,
            fixedCostsEnabled: fixed_costs_enabled,
            fixedCostsHorizonMode: fixed_costs_horizon_mode,
            fixedCostsCutoffDay: fixed_costs_cutoff_day,
            fixedCostsRollingDays: fixed_costs_rolling_days,
            fixedCostsProrateLongIntervals: fixed_costs_prorate_long_intervals,
            fixedCostsIncomeSelection: fixed_costs_income_selection,
            updatedAt: updated_at ?? Date.distantPast
        )
    }
}

nonisolated struct SupabaseFinanceService: FinanceSyncService {
    static let bucket = "finance-attachments"

    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func categories(changedSince: Date?) async throws -> [RemoteTransactionCategory] {
        try await fetch(SupabaseTransactionCategoryRow.self, from: "transaction_categories", changedSince: changedSince).map(\.remote)
    }

    func transactions(changedSince: Date?) async throws -> [RemoteTransaction] {
        try await fetch(SupabaseTransactionRow.self, from: "transactions", changedSince: changedSince).map(\.remote)
    }

    func recurring(changedSince: Date?) async throws -> [RemoteRecurringTransaction] {
        try await fetch(SupabaseRecurringRow.self, from: "recurring_transactions", changedSince: changedSince).map(\.remote)
    }

    func budgets(changedSince: Date?) async throws -> [RemoteFinanceBudget] {
        try await fetch(SupabaseFinanceBudgetRow.self, from: "finance_budgets", changedSince: changedSince).map(\.remote)
    }

    func attachments(changedSince: Date?) async throws -> [RemoteTransactionAttachment] {
        try await fetch(SupabaseAttachmentRow.self, from: "transaction_attachments", changedSince: changedSince).map(\.remote)
    }

    func savingsPots(changedSince: Date?) async throws -> [RemoteFinanceSavingsPot] {
        try await fetch(SupabaseFinanceSavingsPotRow.self, from: "finance_savings_pots", changedSince: changedSince).map(\.remote)
    }

    func savingsPotTransfers(changedSince: Date?) async throws -> [RemoteFinanceSavingsPotTransfer] {
        try await fetch(SupabaseFinanceSavingsPotTransferRow.self, from: "finance_savings_pot_transfers", changedSince: changedSince).map(\.remote)
    }

    func investments(changedSince: Date?) async throws -> [RemoteFinanceInvestment] {
        try await fetch(SupabaseFinanceInvestmentRow.self, from: "finance_investments", changedSince: changedSince).map(\.remote)
    }

    func investmentEntries(changedSince: Date?) async throws -> [RemoteFinanceInvestmentEntry] {
        try await fetch(SupabaseFinanceInvestmentEntryRow.self, from: "finance_investment_entries", changedSince: changedSince).map(\.remote)
    }

    func recurringPlans(changedSince: Date?) async throws -> [RemoteFinanceRecurringPlan] {
        try await fetch(SupabaseFinanceRecurringPlanRow.self, from: "finance_recurring_plans", changedSince: changedSince).map(\.remote)
    }

    func accountState() async throws -> RemoteFinanceAccountState? {
        try await fetch(SupabaseFinanceAccountStateRow.self, from: "finance_account_states", changedSince: nil)
            .first?
            .remote
    }

    func upsert(categories: [RemoteTransactionCategory]) async throws {
        try await upsert(categories.map(SupabaseTransactionCategoryRow.init), into: "transaction_categories")
    }

    func upsert(transactions: [RemoteTransaction]) async throws {
        try await upsert(transactions.map(SupabaseTransactionRow.init), into: "transactions")
    }

    func upsert(recurring: [RemoteRecurringTransaction]) async throws {
        try await upsert(recurring.map(SupabaseRecurringRow.init), into: "recurring_transactions")
    }

    func upsert(budgets: [RemoteFinanceBudget]) async throws {
        try await upsert(budgets.map(SupabaseFinanceBudgetRow.init), into: "finance_budgets")
    }

    func upsert(attachments: [RemoteTransactionAttachment]) async throws {
        try await upsert(attachments.map(SupabaseAttachmentRow.init), into: "transaction_attachments")
    }

    func upsert(savingsPots: [RemoteFinanceSavingsPot]) async throws {
        try await upsert(savingsPots.map(SupabaseFinanceSavingsPotRow.init), into: "finance_savings_pots")
    }

    func upsert(savingsPotTransfers: [RemoteFinanceSavingsPotTransfer]) async throws {
        try await upsert(savingsPotTransfers.map(SupabaseFinanceSavingsPotTransferRow.init), into: "finance_savings_pot_transfers")
    }

    func upsert(investments: [RemoteFinanceInvestment]) async throws {
        try await upsert(investments.map(SupabaseFinanceInvestmentRow.init), into: "finance_investments")
    }

    func upsert(investmentEntries: [RemoteFinanceInvestmentEntry]) async throws {
        try await upsert(investmentEntries.map(SupabaseFinanceInvestmentEntryRow.init), into: "finance_investment_entries")
    }

    func upsert(recurringPlans: [RemoteFinanceRecurringPlan]) async throws {
        try await upsert(recurringPlans.map(SupabaseFinanceRecurringPlanRow.init), into: "finance_recurring_plans")
    }

    func upsert(accountState: RemoteFinanceAccountState) async throws {
        try await upsert([SupabaseFinanceAccountStateRow(accountState)], into: "finance_account_states")
    }

    // Der Pfad traegt die Nutzerkennung voran -- damit steht die Berechtigung im Namen, wie bei
    // den Artikelbildern auch. **Klein geschrieben**: `uuidString` liefert Grossbuchstaben, und
    // ein Vergleich mit `auth.uid()` als Text waere damit nie wahr. Die Richtlinie vergleicht
    // inzwischen als `uuid`, aber der Pfad soll auch beim Nachsehen im Dashboard passen.
    func uploadAttachment(_ data: Data, ownerID: UUID, attachmentID: UUID) async throws -> String {
        let path = "\(ownerID.uuidString.lowercased())/\(attachmentID.uuidString.lowercased())"
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            contentType: "application/octet-stream",
            body: data
        )
        _ = try await transport.send(request)
        return path
    }

    func downloadAttachment(path: String) async throws -> Data {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "GET",
            accessToken: try await sessions.accessToken()
        )
        return try await transport.send(request)
    }

    func deleteAttachment(path: String) async throws {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "DELETE",
            accessToken: try await sessions.accessToken()
        )
        _ = try await transport.send(request)
    }

    func markDeleted(_ ids: [UUID], of kind: FinanceRecordKind) async throws {
        try await transport.markDeleted(ids, in: Self.table(for: kind), accessToken: try await sessions.accessToken())
    }

    func stamps(of kind: FinanceRecordKind, since: Date) async throws -> [RemoteRowStamp] {
        let request = try transport.restRequest(
            table: Self.table(for: kind),
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "id,updated_at"),
                URLQueryItem(name: "updated_at", value: "gte.\(SupabaseDate.string(from: since))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseRowStampRow].self, from: data).map(\.remote)
    }

    private static func table(for kind: FinanceRecordKind) -> String {
        switch kind {
        case .categories: "transaction_categories"
        case .transactions: "transactions"
        case .recurring: "recurring_transactions"
        case .budgets: "finance_budgets"
        case .attachments: "transaction_attachments"
        case .savingsPots: "finance_savings_pots"
        case .savingsPotTransfers: "finance_savings_pot_transfers"
        case .investments: "finance_investments"
        case .investmentEntries: "finance_investment_entries"
        case .recurringPlans: "finance_recurring_plans"
        }
    }

    private func fetch<Row: Decodable>(_ type: Row.Type, from table: String, changedSince: Date?) async throws -> [Row] {
        var query = [URLQueryItem(name: "select", value: "*")]
        if let changedSince {
            query.append(URLQueryItem(name: "updated_at", value: "gt.\(SupabaseDate.string(from: changedSince))"))
        }

        let request = try transport.restRequest(
            table: table,
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([Row].self, from: data)
    }

    // In Haeppchen: eine abgewiesene Zeile darf die uebrigen nicht mitreissen -- dieselbe
    // Erfahrung wie beim Einkauf.
    private func upsert<Row: Encodable>(_ rows: [Row], into table: String) async throws {
        guard !rows.isEmpty else { return }

        for chunk in stride(from: 0, to: rows.count, by: 100).map({ Array(rows[$0..<min($0 + 100, rows.count)]) }) {
            let body = try SupabaseDate.encoder().encode(chunk)
            let request = try transport.restRequest(
                table: table,
                method: "POST",
                accessToken: try await sessions.accessToken(),
                prefer: .upsert,
                body: body
            )
            _ = try await transport.send(request)
        }
    }
}
