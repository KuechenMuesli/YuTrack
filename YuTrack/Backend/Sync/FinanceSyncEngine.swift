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

    private(set) var lastFailure: String? {
        didSet { if lastFailure != nil { failureCount += 1 } }
    }
    private var failureCount = 0

    private var tally = (pushed: 0, removed: 0)
    // Getrennt fuer Takt und Hochladen: der Takt merkt sich dazu den Stand des Servers, das
    // Hochladen nur, was hier seit dem letzten Mal gespeichert wurde.
    private var passMarks = SyncPassMarks()
    private var pushMarks = SyncPassMarks()
    // Der gehaltene Stand des Servers je Art, siehe `RemoteReplica`.
    private let remoteCategories = RemoteReplica<RemoteTransactionCategory>()
    private let remoteTransactions = RemoteReplica<RemoteTransaction>()
    private let remoteRecurring = RemoteReplica<RemoteRecurringTransaction>()
    private let remoteBudgets = RemoteReplica<RemoteFinanceBudget>()
    private let remoteAttachments = RemoteReplica<RemoteTransactionAttachment>()
    private let remoteSavingsPots = RemoteReplica<RemoteFinanceSavingsPot>()
    private let remoteSavingsPotTransfers = RemoteReplica<RemoteFinanceSavingsPotTransfer>()
    private let remoteInvestments = RemoteReplica<RemoteFinanceInvestment>()
    private let remoteInvestmentEntries = RemoteReplica<RemoteFinanceInvestmentEntry>()
    private let remoteRecurringPlans = RemoteReplica<RemoteFinanceRecurringPlan>()
    private let attachmentDigests = BlobDigestCache()

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    func syncIfPossible(in modelContext: ModelContext) async {
        guard backend.isConfigured, !isRunning else { return }

        // **Vor** dem `await` gesetzt, nicht danach: `currentUserID()` haelt an, und in dieser
        // Luecke kommt ein zweiter Aufrufer durch dieselbe Sperre. Beim Start gibt es genau zwei
        // -- `ContentView.task` und der Wechsel nach `.active` --, beide lasen dann denselben
        // lokalen Bestand, bevor einer von beiden etwas eingefuegt hatte, und legten fuer jeden
        // empfangenen Datensatz ein eigenes Objekt an. Daher die kurz doppelten Artikel nach dem
        // Start, waehrend der Server jeden nur einmal fuehrt.
        isRunning = true
        defer { isRunning = false }

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        var state = FinanceSyncState.load(for: userID)
        lastFailure = nil

        await syncCategories(userID: userID, state: &state, in: modelContext)
        await syncSavingsPots(userID: userID, state: &state, in: modelContext)
        await syncInvestments(userID: userID, state: &state, in: modelContext)
        await syncTransactions(userID: userID, state: &state, in: modelContext)
        await syncRecurring(userID: userID, state: &state, in: modelContext)
        await syncSavingsPotTransfers(userID: userID, state: &state, in: modelContext)
        await syncInvestmentEntries(userID: userID, state: &state, in: modelContext)
        await syncRecurringPlans(userID: userID, state: &state, in: modelContext)
        await syncBudgets(userID: userID, state: &state, in: modelContext)
        await syncAttachments(userID: userID, state: &state, in: modelContext)
        await syncAccountState(userID: userID, state: &state, in: modelContext)

        // Blieb das Speichern aus, ist der geeinigte Stand nicht geschrieben -- dann darf sich
        // auch kein Durchgang als erledigt merken.
        guard persist(modelContext) else {
            passMarks = SyncPassMarks()
            return
        }
        state.save(for: userID)
    }

    // Hochgeladen wird sofort, wenn sich hier etwas aendert -- der Takt fragt nur nach, was von
    // anderswo kam. Verglichen wird dafuer allein hier gegen zuletzt geeinigt, ohne den Server zu
    // fragen: sonst haenge das Speichern einer Buchung wieder an einer Antwort aus dem Netz.
    func pushLocalChanges(in modelContext: ModelContext) async {
        guard backend.isConfigured, !isRunning else { return }

        // **Vor** dem `await` gesetzt, nicht danach: `currentUserID()` haelt an, und in dieser
        // Luecke kommt ein zweiter Aufrufer durch dieselbe Sperre. Beim Start gibt es genau zwei
        // -- `ContentView.task` und der Wechsel nach `.active` --, beide lasen dann denselben
        // lokalen Bestand, bevor einer von beiden etwas eingefuegt hatte, und legten fuer jeden
        // empfangenen Datensatz ein eigenes Objekt an. Daher die kurz doppelten Artikel nach dem
        // Start, waehrend der Server jeden nur einmal fuehrt.
        isRunning = true
        defer { isRunning = false }

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        var state = FinanceSyncState.load(for: userID)
        tally = (0, 0)

        if let mark = pushMarks.pending(TransactionCategory.self) {
            let failures = failureCount
            let categories = keyed(TransactionCategory.self, \.id, in: modelContext)
            await pushPending(local: categories.mapValues(Self.fingerprint(of:)), state: &state.categories, kind: .categories) { ids in
                try await self.backend.finance.upsert(categories: ids.compactMap { categories[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(TransactionCategory.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceSavingsPot.self) {
            let failures = failureCount
            let pots = keyed(FinanceSavingsPot.self, \.id, in: modelContext)
            await pushPending(local: pots.mapValues(Self.fingerprint(of:)), state: &state.savingsPots, kind: .savingsPots) { ids in
                try await self.backend.finance.upsert(savingsPots: ids.compactMap { pots[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceSavingsPot.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceInvestment.self) {
            let failures = failureCount
            let investments = keyed(FinanceInvestment.self, \.id, in: modelContext)
            await pushPending(local: investments.mapValues(Self.fingerprint(of:)), state: &state.investments, kind: .investments) { ids in
                try await self.backend.finance.upsert(investments: ids.compactMap { investments[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceInvestment.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(Transaction.self) {
            let failures = failureCount
            let transactions = keyed(Transaction.self, \.id, in: modelContext)
            await pushPending(local: transactions.mapValues(Self.fingerprint(of:)), state: &state.transactions, kind: .transactions) { ids in
                try await self.backend.finance.upsert(transactions: ids.compactMap { transactions[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(Transaction.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(RecurringTransaction.self) {
            let failures = failureCount
            let recurring = keyed(RecurringTransaction.self, \.id, in: modelContext)
            await pushPending(local: recurring.mapValues(Self.fingerprint(of:)), state: &state.recurring, kind: .recurring) { ids in
                try await self.backend.finance.upsert(recurring: ids.compactMap { recurring[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(RecurringTransaction.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceSavingsPotTransfer.self) {
            let failures = failureCount
            let transfers = keyed(FinanceSavingsPotTransfer.self, \.id, in: modelContext)
            await pushPending(local: transfers.mapValues(Self.fingerprint(of:)), state: &state.savingsPotTransfers, kind: .savingsPotTransfers) { ids in
                try await self.backend.finance.upsert(savingsPotTransfers: ids.compactMap { transfers[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceSavingsPotTransfer.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceInvestmentEntry.self) {
            let failures = failureCount
            let entries = keyed(FinanceInvestmentEntry.self, \.id, in: modelContext)
            await pushPending(local: entries.mapValues(Self.fingerprint(of:)), state: &state.investmentEntries, kind: .investmentEntries) { ids in
                try await self.backend.finance.upsert(investmentEntries: ids.compactMap { entries[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceInvestmentEntry.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceRecurringPlan.self) {
            let failures = failureCount
            let plans = keyed(FinanceRecurringPlan.self, \.id, in: modelContext)
            await pushPending(local: plans.mapValues(Self.fingerprint(of:)), state: &state.recurringPlans, kind: .recurringPlans) { ids in
                try await self.backend.finance.upsert(recurringPlans: ids.compactMap { plans[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceRecurringPlan.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceBudget.self) {
            let failures = failureCount
            let budgets = keyed(FinanceBudget.self, \.id, in: modelContext)
            await pushPending(local: budgets.mapValues(Self.fingerprint(of:)), state: &state.budgets, kind: .budgets) { ids in
                try await self.backend.finance.upsert(budgets: ids.compactMap { budgets[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FinanceBudget.self, mark, succeeded: failureCount == failures)
        }

        // Nur die Zeile, nicht die Datei: ein Beleg hat mehrere Megabyte, und ob er hochgeladen
        // ist, entscheidet der volle Abgleich anhand des Inhaltsabdrucks.
        if let mark = pushMarks.pending(TransactionAttachment.self) {
            let failures = failureCount
            let attachments = keyed(TransactionAttachment.self, \.id, in: modelContext)
            await pushPending(local: attachments.mapValues(Self.fingerprint(of:)), state: &state.attachments, kind: .attachments) { ids in
                let payloads = ids.compactMap { attachments[$0] }.compactMap { attachment -> RemoteTransactionAttachment? in
                    guard let transactionID = attachment.transaction?.id else { return nil }
                    return Self.payload(of: attachment, transactionID: transactionID, ownerID: userID)
                }
                try await self.backend.finance.upsert(attachments: payloads)
            }
            pushMarks.settle(TransactionAttachment.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceAccountState.self) {
            let failures = failureCount
            if let localState = localAccountState(in: modelContext) {
                let payload = Self.payload(of: localState, ownerID: userID)
                if payload.fingerprint != state.accountState {
                    do {
                        try await backend.finance.upsert(accountState: payload)
                        state.accountState = payload.fingerprint
                        tally.pushed += 1
                    } catch {
                        report(error)
                    }
                }
            }
            pushMarks.settle(FinanceAccountState.self, mark, succeeded: failureCount == failures)
        }

        state.save(for: userID)

        if tally.pushed + tally.removed > 0 {
            print("[YuTrack] Finanzen hochgeladen: \(tally.pushed) geaendert, \(tally.removed) geloescht")
        }
    }

    // Erst speichern, dann den geeinigten Stand vermerken -- und das Speichern nicht verschlucken.
    // Andersherum stand im geeinigten Stand ein Datensatz, den es hier nach einem gescheiterten
    // Speichern gar nicht mehr gibt: der naechste Durchgang liest "hier weg, dort bekannt" als
    // Loeschung und setzt auf dem Server einen Grabstein. Dieselbe Erfahrung wie beim Einkauf
    // (`persist`).
    private func persist(_ modelContext: ModelContext) -> Bool {
        // **Nur speichern, wenn es etwas zu speichern gibt.** Jede Speicherung meldet sich als
        // `ModelContext.didSave`, und daran haengt einiges: die Aggregate der Finanzen rechnen neu,
        // saemtliche `@Query` werden entwertet, und `pushLocalChanges` bildet Fingerabdruecke ueber
        // den **gesamten** lokalen Bestand. Der Takt laeuft alle acht Sekunden und hat meistens
        // nichts anzuwenden -- bedingungslos gespeichert kostete das genau diese Arbeit im
        // Leerlauf, sichtbar als Ruckler beim Scrollen.
        guard modelContext.hasChanges else { return true }

        do {
            try modelContext.save()
            return true
        } catch {
            lastFailure = error.localizedDescription
            print("[YuTrack] Abgleich Finanzen: Speichern fehlgeschlagen -- \(error)")
            return false
        }
    }

    private func keyed<Model: PersistentModel>(
        _ type: Model.Type,
        _ id: KeyPath<Model, UUID>,
        in modelContext: ModelContext
    ) -> [UUID: Model] {
        let all = (try? modelContext.fetch(FetchDescriptor<Model>())) ?? []
        return Dictionary(all.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func pushPending(
        local: [UUID: String],
        state: inout [UUID: String],
        kind: FinanceRecordKind,
        upload: ([UUID]) async throws -> Void
    ) async {
        let pending = local.filter { state[$0.key] != $0.value }
        let vanished = state.keys.filter { local[$0] == nil }

        // Dieselbe Bremse wie im vollen Abgleich: ist hier alles weg und war es eben noch viel,
        // ist eher der lokale Bestand abhandengekommen, als dass jemand alles geloescht haette.
        guard !(local.isEmpty && vanished.count > 2) else {
            print("[YuTrack] Finanzen hochladen angehalten: haette alles geloescht")
            return
        }

        if !pending.isEmpty {
            do {
                try await upload(Array(pending.keys))
                for (id, fingerprint) in pending { state[id] = fingerprint }
                tally.pushed += pending.count
            } catch {
                report(error)
            }
        }

        guard !vanished.isEmpty else { return }
        do {
            try await backend.finance.markDeleted(vanished, of: kind)
            for id in vanished { state[id] = nil }
            tally.removed += vanished.count
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
        lastFailure = reason
        print("[YuTrack] Finanzen hochladen: \(reason)")
    }

    private func syncCategories(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteCategories.rows(
                probe: { try await self.backend.finance.stamps(of: .categories, since: $0) },
                fetch: { try await self.backend.finance.categories(changedSince: nil) }
            )
        }, "Kategorien") else { return }
        guard let mark = passMarks.pending(TransactionCategory.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(TransactionCategory.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Kategorien)") {
            let local = (try? modelContext.fetch(FetchDescriptor<TransactionCategory>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.categories,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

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
        guard let remote = await fetched({
            try await self.remoteTransactions.rows(
                probe: { try await self.backend.finance.stamps(of: .transactions, since: $0) },
                fetch: { try await self.backend.finance.transactions(changedSince: nil) }
            )
        }, "Buchungen") else { return }
        guard let mark = passMarks.pending(Transaction.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(Transaction.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Buchungen)") {
            let local = (try? modelContext.fetch(FetchDescriptor<Transaction>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.transactions,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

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
            transaction.tagsRaw = payload.tagsRaw
            transaction.recurrenceID = payload.recurrenceID
            transaction.groupShareID = payload.groupShareID
            transaction.savingsPotID = payload.savingsPotID
            state.transactions[id] = Self.fingerprint(of: payload)
        }

        // Was ein anderes Geraet geloescht hat, landet auch hier unter "Zuletzt gelöscht".
        for id in plan.deleteLocally {
            guard let transaction = byID[id] else { continue }
            FinanceTrash.moveToTrash(transaction, in: modelContext)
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
        guard let remote = await fetched({
            try await self.remoteRecurring.rows(
                probe: { try await self.backend.finance.stamps(of: .recurring, since: $0) },
                fetch: { try await self.backend.finance.recurring(changedSince: nil) }
            )
        }, "wiederkehrende Buchungen") else { return }
        guard let mark = passMarks.pending(RecurringTransaction.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(RecurringTransaction.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (wiederkehrende Buchungen)") {
            let local = (try? modelContext.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.recurring,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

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
            recurring.tagsRaw = payload.tags
            recurring.savingsPotID = payload.savingsPotID
            recurring.excludedFromFixedCosts = payload.excludedFromFixedCosts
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
        guard let remote = await fetched({
            try await self.remoteBudgets.rows(
                probe: { try await self.backend.finance.stamps(of: .budgets, since: $0) },
                fetch: { try await self.backend.finance.budgets(changedSince: nil) }
            )
        }, "Budgets") else { return }
        guard let mark = passMarks.pending(FinanceBudget.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceBudget.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Budgets)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceBudget>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.budgets,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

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
            budget.tagFiltersRaw = payload.tagFilters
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

    private func syncSavingsPots(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteSavingsPots.rows(
                probe: { try await self.backend.finance.stamps(of: .savingsPots, since: $0) },
                fetch: { try await self.backend.finance.savingsPots(changedSince: nil) }
            )
        }, "Spartöpfe") else { return }
        guard let mark = passMarks.pending(FinanceSavingsPot.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceSavingsPot.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Spartöpfe)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceSavingsPot>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remotelyDeleted = Set(remote.filter(\.isDeleted).map(\.id))

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.savingsPots,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: remotelyDeleted
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let pot = byID[id] ?? {
                let created = FinanceSavingsPot(
                    name: payload.name,
                    emoji: payload.emoji,
                    baseAmount: payload.baseAmount,
                    sortOrder: payload.sortOrder,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            pot.name = payload.name
            pot.emoji = payload.emoji
            pot.baseAmount = payload.baseAmount
            pot.sortOrder = payload.sortOrder
            state.savingsPots[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let pot = byID[id] else { continue }
            FinanceSavingsPotCleaner.delete(pot, in: modelContext)
            state.savingsPots[id] = nil
        }

        for id in remotelyDeleted where byID[id] == nil {
            state.savingsPots[id] = nil
        }

        for id in plan.push {
            guard let pot = byID[id] else { continue }
            let payload = Self.payload(of: pot, ownerID: userID)
            await push(state: &state.savingsPots, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(savingsPots: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.savingsPots, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(savingsPots: [payload])
            }
        }
    }

    private func syncSavingsPotTransfers(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteSavingsPotTransfers.rows(
                probe: { try await self.backend.finance.stamps(of: .savingsPotTransfers, since: $0) },
                fetch: { try await self.backend.finance.savingsPotTransfers(changedSince: nil) }
            )
        }, "Spartopf-Umbuchungen") else { return }
        guard let mark = passMarks.pending(FinanceSavingsPotTransfer.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceSavingsPotTransfer.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Spartopf-Umbuchungen)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceSavingsPotTransfer>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remotelyDeleted = Set(remote.filter(\.isDeleted).map(\.id))

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.savingsPotTransfers,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: remotelyDeleted
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let transfer = byID[id] ?? {
                let created = FinanceSavingsPotTransfer(
                    potID: payload.potID,
                    title: payload.title,
                    amount: payload.amount,
                    date: payload.date,
                    notes: payload.notes,
                    planID: payload.planID,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            transfer.potID = payload.potID
            transfer.title = payload.title
            transfer.amount = payload.amount
            transfer.date = payload.date
            transfer.notes = payload.notes
            transfer.planID = payload.planID
            state.savingsPotTransfers[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let transfer = byID[id] else { continue }
            modelContext.delete(transfer)
            state.savingsPotTransfers[id] = nil
        }

        for id in remotelyDeleted where byID[id] == nil {
            state.savingsPotTransfers[id] = nil
        }

        for id in plan.push {
            guard let transfer = byID[id] else { continue }
            let payload = Self.payload(of: transfer, ownerID: userID)
            await push(state: &state.savingsPotTransfers, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(savingsPotTransfers: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.savingsPotTransfers, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(savingsPotTransfers: [payload])
            }
        }
    }

    private func syncInvestments(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteInvestments.rows(
                probe: { try await self.backend.finance.stamps(of: .investments, since: $0) },
                fetch: { try await self.backend.finance.investments(changedSince: nil) }
            )
        }, "Investments") else { return }
        guard let mark = passMarks.pending(FinanceInvestment.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceInvestment.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Investments)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceInvestment>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remotelyDeleted = Set(remote.filter(\.isDeleted).map(\.id))

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.investments,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: remotelyDeleted
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let investment = byID[id] ?? {
                let created = FinanceInvestment(
                    name: payload.name,
                    emoji: payload.emoji,
                    initialInvestedAmount: payload.initialInvestedAmount,
                    sortOrder: payload.sortOrder,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            investment.name = payload.name
            investment.emoji = payload.emoji
            investment.initialInvestedAmount = payload.initialInvestedAmount
            investment.sortOrder = payload.sortOrder
            state.investments[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let investment = byID[id] else { continue }
            FinanceInvestmentCleaner.delete(investment, in: modelContext)
            state.investments[id] = nil
        }

        for id in remotelyDeleted where byID[id] == nil {
            state.investments[id] = nil
        }

        for id in plan.push {
            guard let investment = byID[id] else { continue }
            let payload = Self.payload(of: investment, ownerID: userID)
            await push(state: &state.investments, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(investments: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.investments, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(investments: [payload])
            }
        }
    }

    private func syncInvestmentEntries(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteInvestmentEntries.rows(
                probe: { try await self.backend.finance.stamps(of: .investmentEntries, since: $0) },
                fetch: { try await self.backend.finance.investmentEntries(changedSince: nil) }
            )
        }, "Investment-Buchungen") else { return }
        guard let mark = passMarks.pending(FinanceInvestmentEntry.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceInvestmentEntry.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Investment-Buchungen)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceInvestmentEntry>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remotelyDeleted = Set(remote.filter(\.isDeleted).map(\.id))

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.investmentEntries,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: remotelyDeleted
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let entry = byID[id] ?? {
                let created = FinanceInvestmentEntry(
                    investmentID: payload.investmentID,
                    title: payload.title,
                    amount: payload.amount,
                    date: payload.date,
                    notes: payload.notes,
                    planID: payload.planID,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            entry.investmentID = payload.investmentID
            entry.title = payload.title
            entry.amount = payload.amount
            entry.date = payload.date
            entry.notes = payload.notes
            entry.planID = payload.planID
            state.investmentEntries[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let entry = byID[id] else { continue }
            modelContext.delete(entry)
            state.investmentEntries[id] = nil
        }

        for id in remotelyDeleted where byID[id] == nil {
            state.investmentEntries[id] = nil
        }

        for id in plan.push {
            guard let entry = byID[id] else { continue }
            let payload = Self.payload(of: entry, ownerID: userID)
            await push(state: &state.investmentEntries, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(investmentEntries: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.investmentEntries, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(investmentEntries: [payload])
            }
        }
    }

    private func syncRecurringPlans(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteRecurringPlans.rows(
                probe: { try await self.backend.finance.stamps(of: .recurringPlans, since: $0) },
                fetch: { try await self.backend.finance.recurringPlans(changedSince: nil) }
            )
        }, "Sparpläne") else { return }
        guard let mark = passMarks.pending(FinanceRecurringPlan.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceRecurringPlan.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Sparpläne)") {
            let local = (try? modelContext.fetch(FetchDescriptor<FinanceRecurringPlan>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remotelyDeleted = Set(remote.filter(\.isDeleted).map(\.id))

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.recurringPlans,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: remotelyDeleted
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let recurringPlan = byID[id] ?? {
                let created = FinanceRecurringPlan(
                    targetKind: FinanceRecurringPlanTargetKind(rawValue: payload.targetKind) ?? .savingsPot,
                    targetID: payload.targetID,
                    title: payload.title,
                    amount: payload.amount,
                    startDate: payload.startDate,
                    intervalValue: max(payload.intervalValue, 1),
                    intervalUnit: RecurringTransactionIntervalUnit(rawValue: payload.intervalUnit) ?? .month,
                    isActive: payload.isActive,
                    excludedFromFixedCosts: payload.excludedFromFixedCosts,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            recurringPlan.targetKindRaw = payload.targetKind
            recurringPlan.targetID = payload.targetID
            recurringPlan.title = payload.title
            recurringPlan.amount = payload.amount
            recurringPlan.startDate = payload.startDate
            recurringPlan.intervalValue = payload.intervalValue
            recurringPlan.intervalUnitRawValue = payload.intervalUnit
            recurringPlan.isActive = payload.isActive
            recurringPlan.excludedFromFixedCosts = payload.excludedFromFixedCosts
            state.recurringPlans[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let recurringPlan = byID[id] else { continue }
            modelContext.delete(recurringPlan)
            state.recurringPlans[id] = nil
        }

        for id in remotelyDeleted where byID[id] == nil {
            state.recurringPlans[id] = nil
        }

        for id in plan.push {
            guard let recurringPlan = byID[id] else { continue }
            let payload = Self.payload(of: recurringPlan, ownerID: userID)
            await push(state: &state.recurringPlans, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(recurringPlans: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.recurringPlans, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(recurringPlans: [payload])
            }
        }
    }

    private func syncAccountState(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        let remote: RemoteFinanceAccountState?
        do {
            remote = try await backend.finance.accountState()
        } catch {
            let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            lastFailure = reason
            print("[YuTrack] Abgleich Finanzen (Kontostand): \(reason)")
            return
        }

        let local = localAccountState(in: modelContext)
        let localPayload = local.map { Self.payload(of: $0, ownerID: userID) }

        let decision = FinanceAccountStateSync.decide(
            local: localPayload?.fingerprint,
            remote: remote?.fingerprint,
            known: state.accountState
        )

        switch decision {
        case .push:
            guard let localPayload else { return }
            do {
                try await backend.finance.upsert(accountState: localPayload)
                state.accountState = localPayload.fingerprint
            } catch {
                let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
                lastFailure = reason
                print("[YuTrack] Abgleich Finanzen (Kontostand): \(reason)")
            }

        case .apply:
            guard let remote else { return }
            let target = local ?? {
                let created = FinanceAccountState(
                    id: "singleton",
                    balanceOffset: remote.balanceOffset,
                    fixedCostsEnabled: remote.fixedCostsEnabled,
                    fixedCostsHorizonModeRaw: remote.fixedCostsHorizonMode,
                    fixedCostsCutoffDay: remote.fixedCostsCutoffDay,
                    fixedCostsRollingDays: remote.fixedCostsRollingDays,
                    fixedCostsProrateLongIntervals: remote.fixedCostsProrateLongIntervals,
                    fixedCostsIncomeSelectionRaw: remote.fixedCostsIncomeSelection,
                    updatedAt: remote.updatedAt
                )
                modelContext.insert(created)
                return created
            }()
            if target.balanceOffset != remote.balanceOffset {
                target.balanceOffset = remote.balanceOffset
            }
            if target.fixedCostsEnabled != remote.fixedCostsEnabled {
                target.fixedCostsEnabled = remote.fixedCostsEnabled
            }
            if target.fixedCostsHorizonModeRaw != remote.fixedCostsHorizonMode {
                target.fixedCostsHorizonModeRaw = remote.fixedCostsHorizonMode
            }
            if target.fixedCostsCutoffDay != remote.fixedCostsCutoffDay {
                target.fixedCostsCutoffDay = remote.fixedCostsCutoffDay
            }
            if target.fixedCostsRollingDays != remote.fixedCostsRollingDays {
                target.fixedCostsRollingDays = remote.fixedCostsRollingDays
            }
            if target.fixedCostsProrateLongIntervals != remote.fixedCostsProrateLongIntervals {
                target.fixedCostsProrateLongIntervals = remote.fixedCostsProrateLongIntervals
            }
            if target.fixedCostsIncomeSelectionRaw != remote.fixedCostsIncomeSelection {
                target.fixedCostsIncomeSelectionRaw = remote.fixedCostsIncomeSelection
            }
            if target.updatedAt != remote.updatedAt {
                target.updatedAt = remote.updatedAt
            }
            state.accountState = remote.fingerprint

        case .nothing:
            if let remote, state.accountState != remote.fingerprint, localPayload?.fingerprint == remote.fingerprint {
                state.accountState = remote.fingerprint
            }
        }
    }

    private func localAccountState(in modelContext: ModelContext) -> FinanceAccountState? {
        let states = (try? modelContext.fetch(FetchDescriptor<FinanceAccountState>())) ?? []
        guard let primary = states.first(where: { $0.id == "singleton" }) ?? states.first else {
            return nil
        }
        if primary.id != "singleton" {
            primary.id = "singleton"
        }
        if states.count > 1 {
            for duplicate in states where duplicate.persistentModelID != primary.persistentModelID {
                modelContext.delete(duplicate)
            }
        }
        return primary
    }

    // Fingerabdruecke und Nutzlasten. Beide Seiten bilden sie aus denselben Werten -- sonst sieht
    // jeder Abgleich eine Aenderung, wo keine ist, und die Daten laufen im Kreis.

    private static func digest(_ parts: [String]) -> String {
        ShoppingSyncFingerprint.digest(parts)
    }

    private static func money(_ value: Double) -> String { String(format: "%.2f", value) }
    private static func moment(_ value: Date) -> String { String(Int(value.timeIntervalSince1970.rounded())) }

    private static func fingerprint(of category: TransactionCategory) -> String {
        digest([category.name, category.emoji, String(category.sortOrder), money(category.monthlyBudget)])
    }

    private static func fingerprint(of payload: RemoteTransactionCategory) -> String {
        digest([payload.name, payload.emoji, String(payload.sortOrder), money(payload.monthlyBudget)])
    }

    // Beide Seiten muessen dieselben Felder in derselben Reihenfolge nennen -- sonst gilt jede
    // Buchung als beidseitig geaendert, und das heisst: der Server gewinnt.
    private static func fingerprint(of transaction: Transaction) -> String {
        var parts = [
            transaction.title, money(transaction.amount), moment(transaction.date),
            transaction.category, transaction.notes, transaction.tagsRaw,
            transaction.recurrenceID?.uuidString ?? "",
            transaction.groupShareID?.uuidString ?? ""
        ]
        if let savingsPotID = transaction.savingsPotID {
            parts.append(savingsPotID.uuidString.lowercased())
        }
        return digest(parts)
    }

    private static func fingerprint(of payload: RemoteTransaction) -> String {
        var parts = [
            payload.title, money(payload.amount), moment(payload.date),
            payload.category, payload.notes, payload.tagsRaw,
            payload.recurrenceID?.uuidString ?? "",
            payload.groupShareID?.uuidString ?? ""
        ]
        if let savingsPotID = payload.savingsPotID {
            parts.append(savingsPotID.uuidString.lowercased())
        }
        return digest(parts)
    }

    private static func fingerprint(of recurring: RecurringTransaction) -> String {
        var parts = [
            recurring.title, money(recurring.amount), recurring.category, moment(recurring.startDate),
            String(recurring.intervalValue), recurring.intervalUnitRawValue,
            recurring.isActive ? "1" : "0", recurring.reminderLeadTimesRaw, recurring.tagsRaw
        ]
        if let savingsPotID = recurring.savingsPotID {
            parts.append("pot:\(savingsPotID.uuidString.lowercased())")
        }
        if recurring.excludedFromFixedCosts {
            parts.append("excl:1")
        }
        return digest(parts)
    }

    private static func fingerprint(of payload: RemoteRecurringTransaction) -> String {
        var parts = [
            payload.title, money(payload.amount), payload.category, moment(payload.startDate),
            String(payload.intervalValue), payload.intervalUnit,
            payload.isActive ? "1" : "0", payload.reminderLeadTimes, payload.tags
        ]
        if let savingsPotID = payload.savingsPotID {
            parts.append("pot:\(savingsPotID.uuidString.lowercased())")
        }
        if payload.excludedFromFixedCosts {
            parts.append("excl:1")
        }
        return digest(parts)
    }

    private static func fingerprint(of budget: FinanceBudget) -> String {
        digest([
            budget.name, String(budget.sortOrder), budget.categoryNamesRaw,
            budget.titleFiltersRaw, budget.tagFiltersRaw, budget.limitsRaw, budget.selectedPeriodRaw
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceBudget) -> String {
        digest([
            payload.name, String(payload.sortOrder), payload.categoryNames,
            payload.titleFilters, payload.tagFilters, payload.limits, payload.selectedPeriod
        ])
    }

    private static func fingerprint(of pot: FinanceSavingsPot) -> String {
        digest([
            pot.name, pot.emoji, money(pot.baseAmount), String(pot.sortOrder)
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceSavingsPot) -> String {
        digest([
            payload.name, payload.emoji, money(payload.baseAmount), String(payload.sortOrder)
        ])
    }

    private static func fingerprint(of transfer: FinanceSavingsPotTransfer) -> String {
        digest([
            transfer.potID.uuidString.lowercased(),
            transfer.title,
            money(transfer.amount),
            moment(transfer.date),
            transfer.notes,
            transfer.planID?.uuidString.lowercased() ?? ""
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceSavingsPotTransfer) -> String {
        digest([
            payload.potID.uuidString.lowercased(),
            payload.title,
            money(payload.amount),
            moment(payload.date),
            payload.notes,
            payload.planID?.uuidString.lowercased() ?? ""
        ])
    }

    private static func fingerprint(of investment: FinanceInvestment) -> String {
        digest([
            investment.name,
            investment.emoji,
            money(investment.initialInvestedAmount),
            String(investment.sortOrder)
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceInvestment) -> String {
        digest([
            payload.name,
            payload.emoji,
            money(payload.initialInvestedAmount),
            String(payload.sortOrder)
        ])
    }

    private static func fingerprint(of entry: FinanceInvestmentEntry) -> String {
        digest([
            entry.investmentID.uuidString.lowercased(),
            entry.title,
            money(entry.amount),
            moment(entry.date),
            entry.notes,
            entry.planID?.uuidString.lowercased() ?? ""
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceInvestmentEntry) -> String {
        digest([
            payload.investmentID.uuidString.lowercased(),
            payload.title,
            money(payload.amount),
            moment(payload.date),
            payload.notes,
            payload.planID?.uuidString.lowercased() ?? ""
        ])
    }

    private static func fingerprint(of plan: FinanceRecurringPlan) -> String {
        digest([
            plan.targetKindRaw,
            plan.targetID.uuidString.lowercased(),
            plan.title,
            money(plan.amount),
            moment(plan.startDate),
            String(plan.intervalValue),
            plan.intervalUnitRawValue,
            plan.isActive ? "1" : "0",
            plan.excludedFromFixedCosts ? "1" : "0"
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceRecurringPlan) -> String {
        digest([
            payload.targetKind,
            payload.targetID.uuidString.lowercased(),
            payload.title,
            money(payload.amount),
            moment(payload.startDate),
            String(payload.intervalValue),
            payload.intervalUnit,
            payload.isActive ? "1" : "0",
            payload.excludedFromFixedCosts ? "1" : "0"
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
            tagsRaw: transaction.tagsRaw, recurrenceID: transaction.recurrenceID,
            groupShareID: transaction.groupShareID, savingsPotID: transaction.savingsPotID,
            updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of recurring: RecurringTransaction, ownerID: UUID) -> RemoteRecurringTransaction {
        RemoteRecurringTransaction(
            id: recurring.id, ownerID: ownerID, title: recurring.title, amount: recurring.amount,
            category: recurring.category, startDate: recurring.startDate,
            intervalValue: recurring.intervalValue, intervalUnit: recurring.intervalUnitRawValue,
            isActive: recurring.isActive, reminderLeadTimes: recurring.reminderLeadTimesRaw,
            tags: recurring.tagsRaw, savingsPotID: recurring.savingsPotID,
            excludedFromFixedCosts: recurring.excludedFromFixedCosts,
            createdAt: recurring.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of budget: FinanceBudget, ownerID: UUID) -> RemoteFinanceBudget {
        RemoteFinanceBudget(
            id: budget.id, ownerID: ownerID, name: budget.name, sortOrder: budget.sortOrder,
            categoryNames: budget.categoryNamesRaw, titleFilters: budget.titleFiltersRaw,
            tagFilters: budget.tagFiltersRaw,
            limits: budget.limitsRaw, selectedPeriod: budget.selectedPeriodRaw,
            createdAt: budget.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of pot: FinanceSavingsPot, ownerID: UUID) -> RemoteFinanceSavingsPot {
        RemoteFinanceSavingsPot(
            id: pot.id,
            ownerID: ownerID,
            name: pot.name,
            emoji: pot.emoji,
            baseAmount: pot.baseAmount,
            sortOrder: pot.sortOrder,
            createdAt: pot.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of transfer: FinanceSavingsPotTransfer, ownerID: UUID) -> RemoteFinanceSavingsPotTransfer {
        RemoteFinanceSavingsPotTransfer(
            id: transfer.id,
            ownerID: ownerID,
            potID: transfer.potID,
            title: transfer.title,
            amount: transfer.amount,
            date: transfer.date,
            notes: transfer.notes,
            planID: transfer.planID,
            createdAt: transfer.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of investment: FinanceInvestment, ownerID: UUID) -> RemoteFinanceInvestment {
        RemoteFinanceInvestment(
            id: investment.id,
            ownerID: ownerID,
            name: investment.name,
            emoji: investment.emoji,
            initialInvestedAmount: investment.initialInvestedAmount,
            sortOrder: investment.sortOrder,
            createdAt: investment.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of entry: FinanceInvestmentEntry, ownerID: UUID) -> RemoteFinanceInvestmentEntry {
        RemoteFinanceInvestmentEntry(
            id: entry.id,
            ownerID: ownerID,
            investmentID: entry.investmentID,
            title: entry.title,
            amount: entry.amount,
            date: entry.date,
            notes: entry.notes,
            planID: entry.planID,
            createdAt: entry.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of plan: FinanceRecurringPlan, ownerID: UUID) -> RemoteFinanceRecurringPlan {
        RemoteFinanceRecurringPlan(
            id: plan.id,
            ownerID: ownerID,
            targetKind: plan.targetKindRaw,
            targetID: plan.targetID,
            title: plan.title,
            amount: plan.amount,
            startDate: plan.startDate,
            intervalValue: plan.intervalValue,
            intervalUnit: plan.intervalUnitRawValue,
            isActive: plan.isActive,
            excludedFromFixedCosts: plan.excludedFromFixedCosts,
            createdAt: plan.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of accountState: FinanceAccountState, ownerID: UUID) -> RemoteFinanceAccountState {
        RemoteFinanceAccountState(
            ownerID: ownerID,
            balanceOffset: accountState.balanceOffset,
            fixedCostsEnabled: accountState.fixedCostsEnabled,
            fixedCostsHorizonMode: accountState.fixedCostsHorizonModeRaw,
            fixedCostsCutoffDay: accountState.fixedCostsCutoffDay,
            fixedCostsRollingDays: accountState.fixedCostsRollingDays,
            fixedCostsProrateLongIntervals: accountState.fixedCostsProrateLongIntervals,
            fixedCostsIncomeSelection: accountState.fixedCostsIncomeSelectionRaw,
            updatedAt: Date()
        )
    }

    // Belege in zwei Schritten: erst die Zeilen -- wer hat welchen Beleg an welcher Buchung --,
    // dann die Dateien selbst. Getrennt, weil eine Datei mehrere Megabyte hat und der Abgleich
    // alle acht Sekunden laeuft.
    private func syncAttachments(userID: UUID, state: inout FinanceSyncState, in modelContext: ModelContext) async {
        guard let remote = await fetched({
            try await self.remoteAttachments.rows(
                probe: { try await self.backend.finance.stamps(of: .attachments, since: $0) },
                fetch: { try await self.backend.finance.attachments(changedSince: nil) }
            )
        }, "Belege") else { return }
        guard let mark = passMarks.pending(TransactionAttachment.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(TransactionAttachment.self, mark, succeeded: failureCount == failures) }

        let (byID, localPrints) = MainThreadCost.measure("Abgleich Finanzen (Belege)") {
            let local = (try? modelContext.fetch(FetchDescriptor<TransactionAttachment>())) ?? []
            let byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let transactions = (try? modelContext.fetch(FetchDescriptor<Transaction>())) ?? []
        let transactionsByID = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: localPrints,
            known: state.attachments,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: byID.count, remoteCount: remoteByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Finanzen angehalten: haette alles geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            // Ohne seine Buchung hat ein Beleg nirgends hin -- beim naechsten Durchgang ist sie da.
            guard let transaction = transactionsByID[payload.transactionID] else { continue }

            let attachment = byID[id] ?? {
                let created = TransactionAttachment(
                    fileName: payload.fileName,
                    typeIdentifier: payload.typeIdentifier,
                    transaction: transaction,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            attachment.fileName = payload.fileName
            attachment.typeIdentifier = payload.typeIdentifier
            state.attachments[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let attachment = byID[id] else { continue }
            modelContext.delete(attachment)
            state.attachments[id] = nil
            state.attachmentFiles[id] = nil
        }

        for id in plan.push {
            guard let attachment = byID[id], let transactionID = attachment.transaction?.id else { continue }
            let payload = Self.payload(of: attachment, transactionID: transactionID, ownerID: userID)
            await push(state: &state.attachments, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.finance.upsert(attachments: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            // Die Datei bleibt liegen. Zeilen bekommen Grabsteine und lassen sich zurueckholen,
            // Dateien nicht -- eine geloeschte Datei ist endgueltig weg. Ein paar verwaiste Bons
            // im Speicher sind der guenstigere Fehler; aufraeumen laesst sich das spaeter, ein
            // verlorener Beleg nicht.
            await push(state: &state.attachments, id: id, fingerprint: nil) {
                try await self.backend.finance.upsert(attachments: [payload])
            }
            state.attachmentFiles[id] = nil
        }

        // Frisch geholt statt aus `byID`: die Zuordnung von oben kennt nur, was zu Beginn des
        // Durchgangs schon lokal lag. Ein gerade erst angelegter Beleg fehlte darin -- und ohne
        // Pfad laedt nichts, der Beleg blieb eine leere Huelle mit Symbol und Dateityp.
        let current = (try? modelContext.fetch(FetchDescriptor<TransactionAttachment>())) ?? []
        let currentByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Der Pfad steht bewusst nicht im Fingerabdruck -- er aendert sich, ohne dass der Beleg
        // ein anderer wird. Also unabhaengig vom Plan nachziehen, wie bei den Artikelbildern.
        for (id, payload) in remoteByID where !payload.isDeleted {
            guard let attachment = currentByID[id] else { continue }
            if attachment.remoteStoragePath != payload.storagePath {
                attachment.remoteStoragePath = payload.storagePath
                attachment.sharedID = payload.sharedID
            }
        }

        await syncAttachmentFiles(
            userID: userID,
            remotePaths: remoteByID.compactMapValues(\.storagePath),
            state: &state,
            in: modelContext
        )
    }

    // Der Pfad kommt aus der Serverantwort und nicht nur aus dem Modell: so haengt der Download
    // nicht daran, ob ein Zwischenschritt ihn vorher ins Modell geschrieben hat.
    private func syncAttachmentFiles(
        userID: UUID,
        remotePaths: [UUID: String],
        state: inout FinanceSyncState,
        in modelContext: ModelContext
    ) async {
        let attachments = (try? modelContext.fetch(FetchDescriptor<TransactionAttachment>())) ?? []

        for attachment in attachments {
            guard let transactionID = attachment.transaction?.id else { continue }
            let known = state.attachmentFiles[attachment.id]
            let remotePath = remotePaths[attachment.id] ?? attachment.remoteStoragePath

            // Der Abdruck kommt aus dem Zwischenspeicher, die Datei selbst wird erst gelesen, wenn
            // sie wirklich hinausgeht.
            if let digest = attachmentDigests.digest(of: attachment, data: { attachment.data }) {
                if digest == known, remotePath == nil {
                    // Dort geloescht: wir waren uns einig, und der Server kennt die Datei nicht mehr.
                    attachment.data = nil
                    attachmentDigests.remember(attachment, digest: nil)
                    state.attachmentFiles[attachment.id] = nil
                    continue
                }
                guard digest != known, let data = attachment.data else { continue }

                do {
                    let path = try await backend.finance.uploadAttachment(data, ownerID: userID, attachmentID: attachment.id)
                    attachment.remoteStoragePath = path
                    let payload = Self.payload(of: attachment, transactionID: transactionID, ownerID: userID)
                    try await backend.finance.upsert(attachments: [payload])
                    state.attachmentFiles[attachment.id] = digest
                    state.attachments[attachment.id] = Self.fingerprint(of: payload)
                } catch {
                    lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
                    print("[YuTrack] Abgleich Finanzen (Belegdatei): \(error.localizedDescription)")
                }
                continue
            }

            if known != nil {
                do {
                    if let path = attachment.remoteStoragePath {
                        try await backend.finance.deleteAttachment(path: path)
                    }
                    attachment.remoteStoragePath = nil
                    let payload = Self.payload(of: attachment, transactionID: transactionID, ownerID: userID)
                    try await backend.finance.upsert(attachments: [payload])
                    state.attachmentFiles[attachment.id] = nil
                } catch {
                    print("[YuTrack] Abgleich Finanzen (Belegdatei): \(error.localizedDescription)")
                }
                continue
            }

            if let path = remotePath {
                do {
                    let data = try await backend.finance.downloadAttachment(path: path)
                    attachment.data = data
                    attachment.remoteStoragePath = path
                    let digest = ShoppingSyncFingerprint.image(data)
                    attachmentDigests.remember(attachment, digest: digest)
                    state.attachmentFiles[attachment.id] = digest
                } catch {
                    lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
                    print("[YuTrack] Abgleich Finanzen (Belegdatei laden): \(error.localizedDescription)")
                }
            }
        }

        _ = persist(modelContext)
    }

    private static func fingerprint(of attachment: TransactionAttachment) -> String {
        digest([
            attachment.fileName, attachment.typeIdentifier,
            attachment.transaction?.id.uuidString ?? "", moment(attachment.createdAt),
            attachment.sharedID?.uuidString ?? ""
        ])
    }

    private static func fingerprint(of payload: RemoteTransactionAttachment) -> String {
        digest([
            payload.fileName, payload.typeIdentifier,
            payload.transactionID.uuidString, moment(payload.createdAt),
            payload.sharedID?.uuidString ?? ""
        ])
    }

    private static func payload(of attachment: TransactionAttachment, transactionID: UUID, ownerID: UUID) -> RemoteTransactionAttachment {
        RemoteTransactionAttachment(
            id: attachment.id, ownerID: ownerID, transactionID: transactionID,
            fileName: attachment.fileName, typeIdentifier: attachment.typeIdentifier,
            storagePath: attachment.remoteStoragePath, sharedID: attachment.sharedID,
            createdAt: attachment.createdAt,
            updatedAt: Date(), deletedAt: nil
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
