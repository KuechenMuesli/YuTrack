import Foundation
import SwiftData

// Der Abgleich der geteilten Finanzen -- derselbe Dreiervergleich wie ueberall: hier, dort,
// zuletzt geeinigt. Ein eigener Motor neben `FinanceSyncEngine`, weil Gruppen anderen Regeln
// folgen als die eigenen Buchungen: sie haben Mitglieder, nicht einen Eigentuemer, und aus ihren
// Anteilen entstehen private Buchungen (`FinanceGroupMirror`).
@MainActor
final class FinanceGroupSyncEngine {
    static let shared = FinanceGroupSyncEngine()

    private let backend: BackendEnvironment
    private var isRunning = false

    private(set) var lastFailure: String? {
        didSet { if lastFailure != nil { failureCount += 1 } }
    }
    private var failureCount = 0
    private var tally = (pushed: 0, applied: 0, removed: 0)
    private var passMarks = SyncPassMarks()
    private var pushMarks = SyncPassMarks()
    private let remoteGroups = RemoteReplica<RemoteFinanceGroup>()

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    func syncIfPossible(in modelContext: ModelContext) async {
        guard backend.isConfigured, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        var state = FinanceGroupSyncState.load(for: userID)
        lastFailure = nil
        tally = (0, 0, 0)

        await syncGroups(userID: userID, state: &state, in: modelContext)

        // Buchungen und Anteile nur fuer Gruppen, die es danach noch gibt. Was zu einer
        // verschwundenen Gruppe gehoert, geht mit ihr -- ohne geeinigten Stand, damit daraus kein
        // Grabstein fuer die anderen wird.
        let groupIDs = ((try? modelContext.fetch(FetchDescriptor<FinanceGroup>())) ?? []).map(\.id)
        removeOrphans(outside: Set(groupIDs), state: &state, in: modelContext)
        await syncTransactions(groupIDs: groupIDs, userID: userID, state: &state, in: modelContext)
        await syncShares(groupIDs: groupIDs, userID: userID, state: &state, in: modelContext)
        await syncCategoryRules(userID: userID, state: &state, in: modelContext)
        await refreshMembers(groupIDs: groupIDs, userID: userID)

        FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
        // Was sich nicht beim Namen zuordnen liess, bekommt jetzt seine Kategorie -- danach
        // zieht der Spiegel sie nach. Das Modell braucht einen `await`, deshalb nicht im Spiegel.
        if await FinanceGroupCategoryResolver.resolvePending(in: modelContext) {
            FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
        }

        guard persist(modelContext) else {
            passMarks = SyncPassMarks()
            return
        }
        state.save(for: userID)

        if tally != (0, 0, 0) {
            print("[YuTrack] Abgleich Gruppen: \(tally.pushed) hoch, \(tally.applied) herunter, \(tally.removed) entfernt")
        }
    }

    func pushLocalChanges(in modelContext: ModelContext) async {
        guard backend.isConfigured, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        var state = FinanceGroupSyncState.load(for: userID)
        tally = (0, 0, 0)

        if let mark = pushMarks.pending(FinanceGroup.self) {
            let failures = failureCount
            let groups = keyed(FinanceGroup.self, \.id, in: modelContext)
            await pushPending(local: groups.mapValues(Self.fingerprint(of:)), state: &state.groups, kind: .groups) { ids in
                try await self.backend.financeGroups.upsert(groups: ids.compactMap { groups[$0] }.map { Self.payload(of: $0, userID: userID) })
            }
            pushMarks.settle(FinanceGroup.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceGroupTransaction.self) {
            let failures = failureCount
            let transactions = keyed(FinanceGroupTransaction.self, \.id, in: modelContext)
            await pushPending(local: transactions.mapValues(Self.fingerprint(of:)), state: &state.transactions, kind: .transactions) { ids in
                try await self.backend.financeGroups.upsert(transactions: ids.compactMap { transactions[$0] }.map(Self.payload(of:)))
            }
            pushMarks.settle(FinanceGroupTransaction.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceGroupShare.self) {
            let failures = failureCount
            let shares = keyed(FinanceGroupShare.self, \.id, in: modelContext)
            await pushPending(local: shares.mapValues(Self.fingerprint(of:)), state: &state.shares, kind: .shares) { ids in
                try await self.backend.financeGroups.upsert(shares: ids.compactMap { shares[$0] }.map(Self.payload(of:)))
            }
            pushMarks.settle(FinanceGroupShare.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FinanceGroupCategoryRule.self) {
            let failures = failureCount
            let rules = keyed(FinanceGroupCategoryRule.self, \.id, in: modelContext)
            await pushPending(local: rules.mapValues(Self.fingerprint(of:)), state: &state.categoryRules, kind: .categoryRules) { ids in
                try await self.backend.financeGroups.upsert(categoryRules: ids.compactMap { rules[$0] }.map { Self.payload(of: $0, userID: userID) })
            }
            pushMarks.settle(FinanceGroupCategoryRule.self, mark, succeeded: failureCount == failures)
        }

        // Ein eigener Anteil, gerade hier angelegt, soll sofort im eigenen Konto stehen -- nicht
        // erst beim naechsten Takt.
        FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
        if await FinanceGroupCategoryResolver.resolvePending(in: modelContext) {
            FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
            // Die eben entstandene Zuordnung soll mit hinaus, sonst waere sie beim naechsten
            // Takt nur hier.
            let rules = keyed(FinanceGroupCategoryRule.self, \.id, in: modelContext)
            await pushPending(local: rules.mapValues(Self.fingerprint(of:)), state: &state.categoryRules, kind: .categoryRules) { ids in
                try await self.backend.financeGroups.upsert(categoryRules: ids.compactMap { rules[$0] }.map { Self.payload(of: $0, userID: userID) })
            }
        }
        _ = persist(modelContext)
        state.save(for: userID)

        if tally.pushed + tally.removed > 0 {
            print("[YuTrack] Gruppen hochgeladen: \(tally.pushed) geaendert, \(tally.removed) geloescht")
        }
    }

    // Verlassen heisst: erst die Mitgliedschaft auf dem Server, dann der geeinigte Stand, dann der
    // lokale Bestand -- in dieser Reihenfolge, sonst sieht der Planer "hier weg, dort bekannt"
    // und schickt Grabsteine fuer eine Gruppe, die anderen gehoert.
    func leave(group: FinanceGroup, in modelContext: ModelContext) async throws {
        try await backend.financeGroups.leaveGroup(group.id)

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        let groupID = group.id
        var state = FinanceGroupSyncState.load(for: userID)
        let transactions = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? [])
            .filter { $0.groupID == groupID }
        let shares = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupShare>())) ?? [])
            .filter { $0.groupID == groupID }

        state.groups[groupID] = nil
        for transaction in transactions { state.transactions[transaction.id] = nil }
        for share in shares { state.shares[share.id] = nil }
        state.save(for: userID)
        remoteGroups.forget()

        // Die eigenen Buchungen bleiben: was man getragen hat, hat man getragen. Ohne die
        // Bindung an den Anteil sind sie gewoehnliche Buchungen, die der Spiegel nicht anfasst.
        FinanceGroupMirror.detach(shareIDs: Set(shares.map(\.id)), in: modelContext)
        for share in shares { modelContext.delete(share) }
        for transaction in transactions { modelContext.delete(transaction) }
        modelContext.delete(group)
        _ = persist(modelContext)
    }

    private func syncGroups(userID: UUID, state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteGroups.rows(
                probe: { try await self.backend.financeGroups.stamps(of: .groups, since: $0) },
                fetch: { try await self.backend.financeGroups.groups(changedSince: nil) }
            )
        }, "Gruppen") else { return }
        guard let mark = passMarks.pending(FinanceGroup.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroup.self, mark, succeeded: failureCount == failures) }

        let byID = keyed(FinanceGroup.self, \.id, in: modelContext)
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.groups,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let group = byID[id] ?? {
                let created = FinanceGroup(name: payload.name, createdAt: payload.createdAt)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            group.name = payload.name
            group.emoji = payload.emoji
            group.ownerID = payload.ownerID
            state.groups[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let group = byID[id] else { continue }
            modelContext.delete(group)
            state.groups[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let group = byID[id] else { continue }
            let payload = Self.payload(of: group, userID: userID)
            await push(state: &state.groups, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(groups: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.groups, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(groups: [payload])
            }
        }

        // Der Eigentuemer kommt vom Server und steht in keinem Fingerabdruck -- eine Uebergabe
        // aendert sonst nichts Sichtbares.
        for (id, payload) in remoteByID where !payload.isDeleted {
            if let group = byID[id], group.ownerID != payload.ownerID {
                group.ownerID = payload.ownerID
            }
        }
    }

    private func syncTransactions(groupIDs: [UUID], userID: UUID, state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard !groupIDs.isEmpty else { return }
        guard let remote = await loaded({ try await self.backend.financeGroups.transactions(inGroups: groupIDs, changedSince: nil) }, "Gruppenbuchungen") else { return }
        let signature = RemoteSignature.of(remote) &+ UInt64(groupIDs.count)
        guard let mark = passMarks.pending(FinanceGroupTransaction.self, remote: signature) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroupTransaction.self, mark, succeeded: failureCount == failures) }

        let groups = Set(groupIDs)
        let byID = keyed(FinanceGroupTransaction.self, \.id, in: modelContext).filter { groups.contains($0.value.groupID) }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.transactions,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let transaction = byID[id] ?? {
                let created = FinanceGroupTransaction(
                    groupID: payload.groupID, kind: payload.kind, title: payload.title,
                    amount: payload.amount, potAmount: payload.potAmount, date: payload.date,
                    createdBy: payload.createdBy, createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            transaction.groupID = payload.groupID
            transaction.kind = payload.kind
            transaction.title = payload.title
            transaction.amount = payload.amount
            transaction.potAmount = payload.potAmount
            transaction.date = payload.date
            transaction.category = payload.category
            transaction.notes = payload.notes
            transaction.createdBy = payload.createdBy
            state.transactions[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let transaction = byID[id] else { continue }
            modelContext.delete(transaction)
            state.transactions[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let transaction = byID[id] else { continue }
            let payload = Self.payload(of: transaction)
            await push(state: &state.transactions, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(transactions: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.transactions, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(transactions: [payload])
            }
        }
    }

    private func syncShares(groupIDs: [UUID], userID: UUID, state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard !groupIDs.isEmpty else { return }
        guard let remote = await loaded({ try await self.backend.financeGroups.shares(inGroups: groupIDs, changedSince: nil) }, "Anteile") else { return }
        let signature = RemoteSignature.of(remote) &+ UInt64(groupIDs.count)
        guard let mark = passMarks.pending(FinanceGroupShare.self, remote: signature) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroupShare.self, mark, succeeded: failureCount == failures) }

        let groups = Set(groupIDs)
        let byID = keyed(FinanceGroupShare.self, \.id, in: modelContext).filter { groups.contains($0.value.groupID) }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.shares,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let share = byID[id] ?? {
                let created = FinanceGroupShare(
                    transactionID: payload.transactionID, groupID: payload.groupID,
                    userID: payload.userID, amount: payload.amount,
                    createdBy: payload.createdBy, createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            share.transactionID = payload.transactionID
            share.groupID = payload.groupID
            share.userID = payload.userID
            share.amount = payload.amount
            share.createdBy = payload.createdBy
            state.shares[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let share = byID[id] else { continue }
            modelContext.delete(share)
            state.shares[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let share = byID[id] else { continue }
            let payload = Self.payload(of: share)
            await push(state: &state.shares, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(shares: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.shares, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(shares: [payload])
            }
        }
    }

    private let remoteCategoryRules = RemoteReplica<RemoteFinanceGroupCategoryRule>()

    private func syncCategoryRules(userID: UUID, state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteCategoryRules.rows(
                probe: { try await self.backend.financeGroups.stamps(of: .categoryRules, since: $0) },
                fetch: { try await self.backend.financeGroups.categoryRules(changedSince: nil) }
            )
        }, "Kategoriezuordnungen") else { return }
        guard let mark = passMarks.pending(FinanceGroupCategoryRule.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroupCategoryRule.self, mark, succeeded: failureCount == failures) }

        let byID = keyed(FinanceGroupCategoryRule.self, \.id, in: modelContext)
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.categoryRules,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let rule = byID[id] ?? {
                let created = FinanceGroupCategoryRule(groupID: payload.groupID, groupCategory: payload.groupCategory, ownCategory: payload.ownCategory)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            rule.groupID = payload.groupID
            rule.groupCategory = payload.groupCategory
            rule.ownCategory = payload.ownCategory
            rule.isAutomatic = payload.isAutomatic
            state.categoryRules[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let rule = byID[id] else { continue }
            modelContext.delete(rule)
            state.categoryRules[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let rule = byID[id] else { continue }
            let payload = Self.payload(of: rule, userID: userID)
            await push(state: &state.categoryRules, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(categoryRules: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.categoryRules, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(categoryRules: [payload])
            }
        }
    }

    // Mitglieder samt Namen -- fuer die Anzeige, nicht fuer den Bestand. Faellt es aus, bleibt das
    // Verzeichnis, wie es war.
    private func refreshMembers(groupIDs: [UUID], userID: UUID) async {
        guard !groupIDs.isEmpty else {
            FinanceGroupDirectory.shared.update(currentUserID: userID, members: [])
            return
        }
        do {
            let members = try await backend.financeGroups.members(ofGroups: groupIDs)
            let profiles = try await backend.shopping.profiles(ids: Array(Set(members.map(\.userID))))
            FinanceGroupDirectory.shared.update(currentUserID: userID, members: members)
            ShoppingMemberDirectory.shared.merge(profiles: profiles)
        } catch {
            report(error, "Mitglieder")
        }
    }

    private func removeOrphans(outside groups: Set<UUID>, state: inout FinanceGroupSyncState, in modelContext: ModelContext) {
        for transaction in (try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []
        where !groups.contains(transaction.groupID) {
            state.transactions[transaction.id] = nil
            modelContext.delete(transaction)
        }
        let orphanedShares = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupShare>())) ?? [])
            .filter { !groups.contains($0.groupID) }
        guard !orphanedShares.isEmpty else { return }
        // Wie beim Verlassen: die eigenen Buchungen bleiben, nur die Bindung geht.
        FinanceGroupMirror.detach(shareIDs: Set(orphanedShares.map(\.id)), in: modelContext)
        for share in orphanedShares {
            state.shares[share.id] = nil
            modelContext.delete(share)
        }
    }

    // MARK: - Helfer

    private func persist(_ modelContext: ModelContext) -> Bool {
        guard modelContext.hasChanges else { return true }
        do {
            try modelContext.save()
            return true
        } catch {
            lastFailure = error.localizedDescription
            print("[YuTrack] Abgleich Gruppen: Speichern fehlgeschlagen -- \(error)")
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

    private func plan(
        local: [UUID: String],
        known: [UUID: String],
        remote: [UUID: String],
        remotelyDeleted: Set<UUID>,
        localCount: Int,
        remoteCount: Int
    ) -> ShoppingSyncPlanner.Plan? {
        let plan = ShoppingSyncPlanner.plan(local: local, known: known, remote: remote, remotelyDeleted: remotelyDeleted)
        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: localCount, remoteCount: remoteCount) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Gruppen angehalten: haette alles geloescht")
            return nil
        }
        return plan
    }

    private func pushPending(
        local: [UUID: String],
        state: inout [UUID: String],
        kind: FinanceGroupRecordKind,
        upload: ([UUID]) async throws -> Void
    ) async {
        let pending = local.filter { state[$0.key] != $0.value }
        let vanished = state.keys.filter { local[$0] == nil }

        guard !(local.isEmpty && vanished.count > 2) else {
            print("[YuTrack] Gruppen hochladen angehalten: haette alles geloescht")
            return
        }

        if !pending.isEmpty {
            do {
                try await upload(Array(pending.keys))
                for (id, fingerprint) in pending { state[id] = fingerprint }
                tally.pushed += pending.count
            } catch {
                report(error, "hochladen")
            }
        }

        guard !vanished.isEmpty else { return }
        do {
            try await backend.financeGroups.markDeleted(vanished, of: kind)
            for id in vanished { state[id] = nil }
            tally.removed += vanished.count
        } catch {
            report(error, "loeschen")
        }
    }

    private func loaded<T>(_ work: () async throws -> [T], _ what: String) async -> [T]? {
        do {
            return try await work()
        } catch {
            report(error, what)
            return nil
        }
    }

    private func push(
        state: inout [UUID: String],
        id: UUID,
        fingerprint: String?,
        work: @escaping () async throws -> Void
    ) async {
        do {
            try await work()
            state[id] = fingerprint
            tally.pushed += 1
        } catch {
            report(error, "hochladen")
        }
    }

    private func report(_ error: Error, _ what: String) {
        let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
        lastFailure = reason
        print("[YuTrack] Abgleich Gruppen (\(what)): \(reason)")
    }

    // MARK: - Fingerabdruecke und Nutzlasten

    private static func money(_ value: Double) -> String { String(format: "%.2f", value) }
    private static func moment(_ value: Date) -> String { String(Int(value.timeIntervalSince1970.rounded())) }

    private static func fingerprint(of group: FinanceGroup) -> String {
        ShoppingSyncFingerprint.digest([group.name, group.emoji])
    }

    private static func fingerprint(of payload: RemoteFinanceGroup) -> String {
        ShoppingSyncFingerprint.digest([payload.name, payload.emoji])
    }

    private static func fingerprint(of transaction: FinanceGroupTransaction) -> String {
        ShoppingSyncFingerprint.digest([
            transaction.groupID.uuidString, transaction.kindRaw, transaction.title,
            money(transaction.amount), money(transaction.potAmount), moment(transaction.date),
            transaction.category, transaction.notes
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceGroupTransaction) -> String {
        ShoppingSyncFingerprint.digest([
            payload.groupID.uuidString, payload.kind.rawValue, payload.title,
            money(payload.amount), money(payload.potAmount), moment(payload.date),
            payload.category, payload.notes
        ])
    }

    private static func fingerprint(of share: FinanceGroupShare) -> String {
        ShoppingSyncFingerprint.digest([
            share.transactionID.uuidString, share.groupID.uuidString, share.userID.uuidString, money(share.amount)
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceGroupShare) -> String {
        ShoppingSyncFingerprint.digest([
            payload.transactionID.uuidString, payload.groupID.uuidString, payload.userID.uuidString, money(payload.amount)
        ])
    }

    private static func fingerprint(of rule: FinanceGroupCategoryRule) -> String {
        ShoppingSyncFingerprint.digest([rule.groupID.uuidString, rule.groupCategory, rule.ownCategory, rule.isAutomatic ? "1" : "0"])
    }

    private static func fingerprint(of payload: RemoteFinanceGroupCategoryRule) -> String {
        ShoppingSyncFingerprint.digest([payload.groupID.uuidString, payload.groupCategory, payload.ownCategory, payload.isAutomatic ? "1" : "0"])
    }

    private static func payload(of rule: FinanceGroupCategoryRule, userID: UUID) -> RemoteFinanceGroupCategoryRule {
        RemoteFinanceGroupCategoryRule(
            id: rule.id, ownerID: userID, groupID: rule.groupID, groupCategory: rule.groupCategory,
            ownCategory: rule.ownCategory, isAutomatic: rule.isAutomatic, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of group: FinanceGroup, userID: UUID) -> RemoteFinanceGroup {
        RemoteFinanceGroup(
            id: group.id, ownerID: group.ownerID ?? userID, name: group.name, emoji: group.emoji,
            createdAt: group.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of transaction: FinanceGroupTransaction) -> RemoteFinanceGroupTransaction {
        RemoteFinanceGroupTransaction(
            id: transaction.id, groupID: transaction.groupID, createdBy: transaction.createdBy,
            kind: transaction.kind, title: transaction.title, amount: transaction.amount,
            potAmount: transaction.potAmount, date: transaction.date, category: transaction.category,
            notes: transaction.notes, createdAt: transaction.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func payload(of share: FinanceGroupShare) -> RemoteFinanceGroupShare {
        RemoteFinanceGroupShare(
            id: share.id, transactionID: share.transactionID, groupID: share.groupID, userID: share.userID,
            amount: share.amount, createdBy: share.createdBy, createdAt: share.createdAt,
            updatedAt: Date(), deletedAt: nil
        )
    }
}
