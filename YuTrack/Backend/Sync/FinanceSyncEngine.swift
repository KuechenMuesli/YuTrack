import CryptoKit
import Foundation
import SwiftData

// Derselbe Dreiervergleich wie beim Einkauf -- hier, dort, zuletzt geeinigt -- nur ueber fuenf
// Arten von Datensaetzen. Geschrieben wird weiterhin sofort lokal, der Abgleich laeuft danach.
@MainActor
final class FinanceSyncEngine {
    static let shared = FinanceSyncEngine()

    private let backend: BackendEnvironment
    private var isRunning = false
    private var scheduledSync: Task<Void, Never>?

    private(set) var lastFailure: String?

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    func requestSync(in modelContext: ModelContext) {
        scheduledSync?.cancel()
        scheduledSync = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await self?.syncIfPossible(in: modelContext)
        }
    }

    func syncIfPossible(in modelContext: ModelContext) async {
        guard backend.isConfigured, !isRunning else { return }
        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        isRunning = true
        defer { isRunning = false }

        var state = FinanceSyncState.load(for: userID)
        lastFailure = nil

        await syncCategories(userID: userID, state: &state, in: modelContext)
        await syncTransactions(userID: userID, state: &state, in: modelContext)
        await syncRecurring(userID: userID, state: &state, in: modelContext)
        await syncBudgets(userID: userID, state: &state, in: modelContext)

        state.save(for: userID)
        try? modelContext.save()
    }

    private func syncCategories(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        let local = (try? modelContext.fetch(FetchDescriptor<TransactionCategory>())) ?? []
        let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let remote = await fetched({ try await self.backend.finance.categories(changedSince: nil) }, "Kategorien") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.categories,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let category = byID[id] ?? {
                let created = TransactionCategory(name: payload.name, emoji: payload.emoji, sortOrder: payload.sortOrder)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            category.name = payload.name
            category.emoji = payload.emoji
            category.sortOrder = payload.sortOrder
            category.monthlyBudget = payload.monthlyBudget
            state.categories[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let category = byID[id] else { continue }
            modelContext.delete(category)
            state.categories[id] = nil
        }

        for id in plan.push {
            guard let category = byID[id] else { continue }
            let payload = Self.payload(of: category, ownerID: userID)
            await push(state: &state.categories, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(categories: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.categories, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(categories: [payload])
            }
        }
    }

    private func syncTransactions(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        let local = (try? modelContext.fetch(FetchDescriptor<Transaction>())) ?? []
        let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let remote = await fetched({ try await self.backend.finance.transactions(changedSince: nil) }, "Buchungen") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.transactions,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let transaction = byID[id] ?? {
                let created = Transaction(title: payload.title, amount: payload.amount, date: payload.date, category: payload.category)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            transaction.title = payload.title
            transaction.amount = payload.amount
            transaction.date = payload.date
            transaction.category = payload.category
            transaction.notes = payload.notes
            transaction.recurrenceID = payload.recurrenceID
            state.transactions[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let transaction = byID[id] else { continue }
            modelContext.delete(transaction)
            state.transactions[id] = nil
        }

        for id in plan.push {
            guard let transaction = byID[id] else { continue }
            let payload = Self.payload(of: transaction, ownerID: userID)
            await push(state: &state.transactions, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(transactions: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.transactions, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(transactions: [payload])
            }
        }
    }

    private func syncRecurring(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        let local = (try? modelContext.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let remote = await fetched({ try await self.backend.finance.recurring(changedSince: nil) }, "wiederkehrende Buchungen") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.recurring,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let recurring = byID[id] ?? {
                let created = RecurringTransaction(
                    title: payload.title,
                    amount: payload.amount,
                    category: payload.category,
                    startDate: payload.startDate,
                    intervalValue: max(payload.intervalValue, 1),
                    intervalUnit: RecurringTransactionIntervalUnit(rawValue: payload.intervalUnit) ?? .month
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            recurring.title = payload.title
            recurring.amount = payload.amount
            recurring.category = payload.category
            recurring.startDate = payload.startDate
            recurring.intervalValue = payload.intervalValue
            recurring.intervalUnitRawValue = payload.intervalUnit
            recurring.isActive = payload.isActive
            recurring.reminderLeadTimesRaw = payload.reminderLeadTimes
            state.recurring[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let recurring = byID[id] else { continue }
            modelContext.delete(recurring)
            state.recurring[id] = nil
        }

        for id in plan.push {
            guard let recurring = byID[id] else { continue }
            let payload = Self.payload(of: recurring, ownerID: userID)
            await push(state: &state.recurring, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(recurring: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.recurring, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(recurring: [payload])
            }
        }
    }

    private func syncBudgets(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        let local = (try? modelContext.fetch(FetchDescriptor<FinanceBudget>())) ?? []
        let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let remote = await fetched({ try await self.backend.finance.budgets(changedSince: nil) }, "Budgets") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.budgets,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let budget = byID[id] ?? {
                let created = FinanceBudget(name: payload.name)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            budget.name = payload.name
            budget.sortOrder = payload.sortOrder
            budget.categoryNamesRaw = payload.categoryNames
            budget.titleFiltersRaw = payload.titleFilters
            budget.limitsRaw = payload.limits
            budget.selectedPeriodRaw = payload.selectedPeriod
            state.budgets[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let budget = byID[id] else { continue }
            modelContext.delete(budget)
            state.budgets[id] = nil
        }

        for id in plan.push {
            guard let budget = byID[id] else { continue }
            let payload = Self.payload(of: budget, ownerID: userID)
            await push(state: &state.budgets, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(budgets: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.budgets, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(budgets: [payload])
            }
        }
    }

    // Fingerabdruecke und Nutzlasten. Beide Seiten bilden sie aus denselben Werten -- sonst sieht
    // jeder Abgleich eine Aenderung, wo keine ist, und die Daten laufen im Kreis.

    private static func digest(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\u{1E}").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func money(_ value: Double) -> String { String(format: "%.2f", value) }
    private static func moment(_ value: Date) -> String { String(Int(value.timeIntervalSince1970.rounded())) }

    private static func fingerprint(of category: TransactionCategory) -> String {
        digest([category.name, category.emoji, String(category.sortOrder), money(category.monthlyBudget)])
    }

    private static func fingerprint(of payload: RemoteTransactionCategory) -> String {
        digest([payload.name, payload.emoji, String(payload.sortOrder), money(payload.monthlyBudget)])
    }

    private static func fingerprint(of transaction: Transaction) -> String {
        digest([
            transaction.title, money(transaction.amount), moment(transaction.date),
            transaction.category, transaction.notes, transaction.recurrenceID?.uuidString ?? ""
        ])
    }

    private static func fingerprint(of payload: RemoteTransaction) -> String {
        digest([
            payload.title, money(payload.amount), moment(payload.date),
            payload.category, payload.notes, payload.recurrenceID?.uuidString ?? ""
        ])
    }

    private static func fingerprint(of recurring: RecurringTransaction) -> String {
        digest([
            recurring.title, money(recurring.amount), recurring.category, moment(recurring.startDate),
            String(recurring.intervalValue), recurring.intervalUnitRawValue,
            recurring.isActive ? "1" : "0", recurring.reminderLeadTimesRaw
        ])
    }

    private static func fingerprint(of payload: RemoteRecurringTransaction) -> String {
        digest([
            payload.title, money(payload.amount), payload.category, moment(payload.startDate),
            String(payload.intervalValue), payload.intervalUnit,
            payload.isActive ? "1" : "0", payload.reminderLeadTimes
        ])
    }

    private static func fingerprint(of budget: FinanceBudget) -> String {
        digest([
            budget.name, String(budget.sortOrder), budget.categoryNamesRaw,
            budget.titleFiltersRaw, budget.limitsRaw, budget.selectedPeriodRaw
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceBudget) -> String {
        digest([
            payload.name, String(payload.sortOrder), payload.categoryNames,
            payload.titleFilters, payload.limits, payload.selectedPeriod
        ])
    }

    private static func payload(of category: TransactionCategory, ownerID: UUID) -> RemoteTransactionCategory {
        RemoteTransactionCategory(
            id: category.id, ownerID: ownerID, name: category.name, emoji: category.emoji,
            sortOrder: category.sortOrder, monthlyBudget: category.monthlyBudget,
            updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of transaction: Transaction, ownerID: UUID) -> RemoteTransaction {
        RemoteTransaction(
            id: transaction.id, ownerID: ownerID, title: transaction.title, amount: transaction.amount,
            date: transaction.date, category: transaction.category, notes: transaction.notes,
            recurrenceID: transaction.recurrenceID, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of recurring: RecurringTransaction, ownerID: UUID) -> RemoteRecurringTransaction {
        RemoteRecurringTransaction(
            id: recurring.id, ownerID: ownerID, title: recurring.title, amount: recurring.amount,
            category: recurring.category, startDate: recurring.startDate,
            intervalValue: recurring.intervalValue, intervalUnit: recurring.intervalUnitRawValue,
            isActive: recurring.isActive, reminderLeadTimes: recurring.reminderLeadTimesRaw,
            createdAt: recurring.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of budget: FinanceBudget, ownerID: UUID) -> RemoteFinanceBudget {
        RemoteFinanceBudget(
            id: budget.id, ownerID: ownerID, name: budget.name, sortOrder: budget.sortOrder,
            categoryNames: budget.categoryNamesRaw, titleFilters: budget.titleFiltersRaw,
            limits: budget.limitsRaw, selectedPeriod: budget.selectedPeriodRaw,
            createdAt: budget.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    // Ein fehlgeschlagener Abruf darf nicht stillschweigend enden: sonst sieht ein Geraet, das
    // nichts empfaengt, genauso aus wie eines, fuer das es nichts zu empfangen gibt.
    private func fetched<T>(_ work: () async throws -> [T], _ what: String) async -> [T]? {
        do {
            return try await work()
        } catch {
            let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            lastFailure = reason
            print("[YuTrack] Abgleich Finanzen (\(what)): \(reason)")
            return nil
        }
    }

    // Einzeln, damit eine abgewiesene Zeile die uebrigen nicht mitreisst -- die Erfahrung aus dem
    // Einkauf. Der geeinigte Stand wird nur vermerkt, wenn es tatsaechlich ankam.
    private func push(
        state: inout [UUID: String],
        id: UUID,
        fingerprint: String?,
        work: @escaping () async throws -> Void
    ) async {
        do {
            try await work()
            state[id] = fingerprint
        } catch {
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            print("[YuTrack] Abgleich Finanzen: \(error.localizedDescription)")
        }
    }
}
