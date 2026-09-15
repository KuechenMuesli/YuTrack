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
    private let attachmentDigests = BlobDigestCache()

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
        await syncCategories(groupIDs: groupIDs, state: &state, in: modelContext)
        await syncTransactions(groupIDs: groupIDs, userID: userID, state: &state, in: modelContext)
        await syncShares(groupIDs: groupIDs, userID: userID, state: &state, in: modelContext)
        await syncAttachments(groupIDs: groupIDs, userID: userID, state: &state, in: modelContext)
        await syncCategoryRules(userID: userID, state: &state, in: modelContext)
        await refreshMembers(groupIDs: groupIDs, userID: userID, in: modelContext)

        FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
        // Was sich nicht beim Namen zuordnen liess, bekommt jetzt seine Kategorie -- danach
        // zieht der Spiegel sie nach. Das Modell braucht einen `await`, deshalb nicht im Spiegel.
        if await FinanceGroupCategoryResolver.resolvePending(in: modelContext) {
            FinanceGroupMirror.reconcile(userID: userID, mirrored: &state.mirrored, in: modelContext)
        }

        let applied = modelContext.hasChanges
        guard persist(modelContext) else {
            passMarks = SyncPassMarks()
            return
        }
        state.save(for: userID)
        if applied {
            UnreadIndicators.shared.refreshFinanceGroups(in: modelContext)
        }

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

        if let mark = pushMarks.pending(FinanceGroupCategory.self) {
            let failures = failureCount
            let categories = keyed(FinanceGroupCategory.self, \.id, in: modelContext)
            await pushPending(local: categories.mapValues(Self.fingerprint(of:)), state: &state.categories, kind: .categories) { ids in
                try await self.backend.financeGroups.upsert(categories: ids.compactMap { categories[$0] }.map(Self.payload(of:)))
            }
            pushMarks.settle(FinanceGroupCategory.self, mark, succeeded: failureCount == failures)
        }

        // Die Zeilen der Belege gehen sofort hinaus, die Dateien bleiben beim Takt -- ein paar
        // Megabyte gehoeren nicht an jede Speicherung, dieselbe Regel wie bei den eigenen Belegen.
        if let mark = pushMarks.pending(FinanceGroupAttachment.self) {
            let failures = failureCount
            let attachments = keyed(FinanceGroupAttachment.self, \.id, in: modelContext)
            await pushPending(local: attachments.mapValues(Self.fingerprint(of:)), state: &state.attachments, kind: .attachments) { ids in
                try await self.backend.financeGroups.upsert(attachments: ids.compactMap { attachments[$0] }.map(Self.payload(of:)))
            }
            pushMarks.settle(FinanceGroupAttachment.self, mark, succeeded: failureCount == failures)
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
        FinanceGroupUnreadStore.forget(groupID: group.id)

        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        let groupID = group.id
        var state = FinanceGroupSyncState.load(for: userID)
        let transactions = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? [])
            .filter { $0.groupID == groupID }
        let shares = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupShare>())) ?? [])
            .filter { $0.groupID == groupID }
        let categories = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupCategory>())) ?? [])
            .filter { $0.groupID == groupID }
        let attachments = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupAttachment>())) ?? [])
            .filter { $0.groupID == groupID }

        state.groups[groupID] = nil
        for transaction in transactions { state.transactions[transaction.id] = nil }
        for share in shares { state.shares[share.id] = nil }
        for category in categories { state.categories[category.id] = nil }
        for attachment in attachments {
            state.attachments[attachment.id] = nil
            state.attachmentFiles[attachment.id] = nil
        }
        state.save(for: userID)
        remoteGroups.forget()

        // Die eigenen Buchungen bleiben: was man getragen hat, hat man getragen. Ohne die
        // Bindung an den Anteil sind sie gewoehnliche Buchungen, die der Spiegel nicht anfasst.
        FinanceGroupMirror.detach(shareIDs: Set(shares.map(\.id)), in: modelContext)
        for share in shares { modelContext.delete(share) }
        for attachment in attachments { modelContext.delete(attachment) }
        for transaction in transactions { modelContext.delete(transaction) }
        for category in categories { modelContext.delete(category) }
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
            transaction.mentionedUserIDs = payload.mentionedUserIDs
            transaction.createdBy = payload.createdBy
            state.transactions[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        // Was ein Mitglied geloescht hat, landet auch hier unter "Zuletzt gelöscht" -- mit den
        // Anteilen und Belegen, die zu diesem Zeitpunkt noch da sind. Ihre eigenen Grabsteine
        // folgen in den Durchgaengen danach und treffen dann nichts mehr.
        for id in plan.deleteLocally {
            guard let transaction = byID[id] else { continue }
            let shares = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupShare>(predicate: #Predicate { $0.transactionID == id }))) ?? [])
            let attachments = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupAttachment>(predicate: #Predicate { $0.transactionID == id }))) ?? [])
            FinanceTrash.moveToTrash(transaction, shares: shares, attachments: attachments, in: modelContext)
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

    private func syncCategories(groupIDs: [UUID], state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard !groupIDs.isEmpty else { return }
        guard let remote = await loaded({ try await self.backend.financeGroups.categories(inGroups: groupIDs, changedSince: nil) }, "Gruppenkategorien") else { return }
        let signature = RemoteSignature.of(remote) &+ UInt64(groupIDs.count)
        guard let mark = passMarks.pending(FinanceGroupCategory.self, remote: signature) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroupCategory.self, mark, succeeded: failureCount == failures) }

        let groups = Set(groupIDs)
        let byID = keyed(FinanceGroupCategory.self, \.id, in: modelContext).filter { groups.contains($0.value.groupID) }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.categories,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let category = byID[id] ?? {
                let created = FinanceGroupCategory(
                    groupID: payload.groupID, name: payload.name, emoji: payload.emoji,
                    sortOrder: payload.sortOrder, createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            category.groupID = payload.groupID
            category.name = payload.name
            category.emoji = payload.emoji
            category.sortOrder = payload.sortOrder
            state.categories[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let category = byID[id] else { continue }
            modelContext.delete(category)
            state.categories[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let category = byID[id] else { continue }
            let payload = Self.payload(of: category)
            await push(state: &state.categories, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(categories: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.categories, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(categories: [payload])
            }
        }
    }

    // Belege in zwei Schritten wie bei den eigenen Finanzen: erst die Zeilen, dann die Dateien.
    private func syncAttachments(groupIDs: [UUID], userID: UUID, state: inout FinanceGroupSyncState, in modelContext: ModelContext) async {
        guard !groupIDs.isEmpty else { return }
        guard let remote = await loaded({ try await self.backend.financeGroups.attachments(inGroups: groupIDs, changedSince: nil) }, "Gruppenbelege") else { return }
        let signature = RemoteSignature.of(remote) &+ UInt64(groupIDs.count)
        guard let mark = passMarks.pending(FinanceGroupAttachment.self, remote: signature) else { return }
        let failures = failureCount
        defer { passMarks.settle(FinanceGroupAttachment.self, mark, succeeded: failureCount == failures) }

        let groups = Set(groupIDs)
        let byID = keyed(FinanceGroupAttachment.self, \.id, in: modelContext).filter { groups.contains($0.value.groupID) }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let transactionIDs = Set(((try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []).map(\.id))

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.attachments,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            // Ohne seine Buchung hat ein Beleg nirgends hin -- beim naechsten Durchgang ist sie da.
            guard transactionIDs.contains(payload.transactionID) else { continue }
            let attachment = byID[id] ?? {
                let created = FinanceGroupAttachment(
                    transactionID: payload.transactionID, groupID: payload.groupID,
                    fileName: payload.fileName, typeIdentifier: payload.typeIdentifier,
                    createdBy: payload.createdBy, createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            attachment.transactionID = payload.transactionID
            attachment.groupID = payload.groupID
            attachment.fileName = payload.fileName
            attachment.typeIdentifier = payload.typeIdentifier
            attachment.createdBy = payload.createdBy
            state.attachments[id] = Self.fingerprint(of: payload)
            tally.applied += 1
        }

        for id in plan.deleteLocally {
            guard let attachment = byID[id] else { continue }
            modelContext.delete(attachment)
            state.attachments[id] = nil
            state.attachmentFiles[id] = nil
            tally.removed += 1
        }

        for id in plan.push {
            guard let attachment = byID[id] else { continue }
            let payload = Self.payload(of: attachment)
            await push(state: &state.attachments, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.financeGroups.upsert(attachments: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            // Die Datei bleibt liegen -- ein Grabstein laesst sich zurueckholen, eine Datei nicht.
            await push(state: &state.attachments, id: id, fingerprint: nil) {
                try await self.backend.financeGroups.upsert(attachments: [payload])
            }
            state.attachmentFiles[id] = nil
        }

        // Der Pfad steht nicht im Fingerabdruck -- also unabhaengig vom Plan nachziehen, aus
        // einem frischen Fetch, damit ein eben angelegter Beleg nicht ohne Pfad bleibt.
        let current = keyed(FinanceGroupAttachment.self, \.id, in: modelContext)
        for (id, payload) in remoteByID where !payload.isDeleted {
            guard let attachment = current[id], attachment.remoteStoragePath != payload.storagePath else { continue }
            attachment.remoteStoragePath = payload.storagePath
        }

        await syncAttachmentFiles(
            attachments: current.values.filter { groups.contains($0.groupID) },
            remotePaths: remoteByID.compactMapValues(\.storagePath),
            state: &state
        )
    }

    private func syncAttachmentFiles(
        attachments: [FinanceGroupAttachment],
        remotePaths: [UUID: String],
        state: inout FinanceGroupSyncState
    ) async {
        for attachment in attachments {
            let known = state.attachmentFiles[attachment.id]
            let remotePath = remotePaths[attachment.id] ?? attachment.remoteStoragePath

            if let digest = attachmentDigests.digest(of: attachment, data: { attachment.data }) {
                if digest == known, remotePath == nil {
                    attachment.data = nil
                    attachmentDigests.remember(attachment, digest: nil)
                    state.attachmentFiles[attachment.id] = nil
                    continue
                }
                guard digest != known, let data = attachment.data else { continue }
                do {
                    let path = try await backend.financeGroups.uploadAttachment(data, groupID: attachment.groupID, attachmentID: attachment.id)
                    attachment.remoteStoragePath = path
                    let payload = Self.payload(of: attachment)
                    try await backend.financeGroups.upsert(attachments: [payload])
                    state.attachmentFiles[attachment.id] = digest
                    state.attachments[attachment.id] = Self.fingerprint(of: payload)
                } catch {
                    report(error, "Belegdatei")
                }
                continue
            }

            if known != nil {
                do {
                    if let path = attachment.remoteStoragePath {
                        try await backend.financeGroups.deleteAttachment(path: path)
                    }
                    attachment.remoteStoragePath = nil
                    try await backend.financeGroups.upsert(attachments: [Self.payload(of: attachment)])
                    state.attachmentFiles[attachment.id] = nil
                } catch {
                    report(error, "Belegdatei")
                }
                continue
            }

            if let path = remotePath {
                do {
                    let data = try await backend.financeGroups.downloadAttachment(path: path)
                    attachment.data = data
                    attachment.remoteStoragePath = path
                    let digest = ShoppingSyncFingerprint.image(data)
                    attachmentDigests.remember(attachment, digest: digest)
                    state.attachmentFiles[attachment.id] = digest
                } catch {
                    report(error, "Belegdatei laden")
                }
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
    private func refreshMembers(groupIDs: [UUID], userID: UUID, in modelContext: ModelContext) async {
        guard !groupIDs.isEmpty else {
            FinanceGroupDirectory.shared.update(currentUserID: userID, members: [])
            return
        }
        do {
            let members = try await backend.financeGroups.members(ofGroups: groupIDs)
            let profiles = try await backend.shopping.profiles(ids: Array(Set(members.map(\.userID))))
            let photos = await profilePhotos(for: profiles, userID: userID, in: modelContext)
            FinanceGroupDirectory.shared.update(currentUserID: userID, members: members)
            ShoppingMemberDirectory.shared.merge(profiles: profiles, photos: photos)
            await SeatStatusRefresher.shared.refresh(using: backend)
        } catch {
            report(error, "Mitglieder")
        }
    }

    // Die Bilder der Mitglieder -- wie beim Einkauf nur geholt, wenn sich das Profil bewegt hat
    // (`updatedAt`), und das eigene aus den Einstellungen, damit man sich selbst auch sieht.
    private var memberPhotos: [UUID: (updatedAt: Date, data: Data)] = [:]

    private func profilePhotos(for profiles: [RemoteProfile], userID: UUID, in modelContext: ModelContext) async -> [UUID: Data] {
        var photos: [UUID: Data] = [:]
        let settings = (try? modelContext.fetch(FetchDescriptor<UserSettings>()))?.first
        if let own = settings?.shareAvatarPhotoData {
            photos[userID] = own
        }
        for profile in profiles where profile.userID != userID {
            guard let path = profile.avatarPath else {
                memberPhotos[profile.userID] = nil
                continue
            }
            if let updatedAt = profile.updatedAt, let cached = memberPhotos[profile.userID], cached.updatedAt == updatedAt {
                photos[profile.userID] = cached.data
                continue
            }
            guard let data = try? await backend.images.downloadProfilePhoto(path: path) else { continue }
            photos[profile.userID] = data
            if let updatedAt = profile.updatedAt {
                memberPhotos[profile.userID] = (updatedAt, data)
            }
        }
        return photos
    }

    private func removeOrphans(outside groups: Set<UUID>, state: inout FinanceGroupSyncState, in modelContext: ModelContext) {
        for transaction in (try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []
        where !groups.contains(transaction.groupID) {
            state.transactions[transaction.id] = nil
            modelContext.delete(transaction)
        }
        for category in (try? modelContext.fetch(FetchDescriptor<FinanceGroupCategory>())) ?? []
        where !groups.contains(category.groupID) {
            state.categories[category.id] = nil
            modelContext.delete(category)
        }
        for attachment in (try? modelContext.fetch(FetchDescriptor<FinanceGroupAttachment>())) ?? []
        where !groups.contains(attachment.groupID) {
            state.attachments[attachment.id] = nil
            state.attachmentFiles[attachment.id] = nil
            modelContext.delete(attachment)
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
        ShoppingSyncFingerprint.digest(transactionParts(
            groupID: transaction.groupID, kind: transaction.kindRaw, title: transaction.title,
            amount: transaction.amount, potAmount: transaction.potAmount, date: transaction.date,
            category: transaction.category, notes: transaction.notes, mentioned: transaction.mentionedUserIDs
        ))
    }

    private static func fingerprint(of payload: RemoteFinanceGroupTransaction) -> String {
        ShoppingSyncFingerprint.digest(transactionParts(
            groupID: payload.groupID, kind: payload.kind.rawValue, title: payload.title,
            amount: payload.amount, potAmount: payload.potAmount, date: payload.date,
            category: payload.category, notes: payload.notes, mentioned: payload.mentionedUserIDs
        ))
    }

    // Die Markierungen kommen nur dazu, wenn es welche gibt: sonst gaelte nach dem Update jede
    // Buchung als beidseitig geaendert und ginge einmal komplett hinaus.
    private static func transactionParts(
        groupID: UUID, kind: String, title: String, amount: Double, potAmount: Double, date: Date,
        category: String, notes: String, mentioned: [UUID]
    ) -> [String] {
        var parts = [groupID.uuidString, kind, title, money(amount), money(potAmount), moment(date), category, notes]
        if !mentioned.isEmpty {
            parts.append(FinanceGroupMentions.encode(mentioned))
        }
        return parts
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

    private static func fingerprint(of category: FinanceGroupCategory) -> String {
        ShoppingSyncFingerprint.digest([category.groupID.uuidString, category.name, category.emoji, String(category.sortOrder)])
    }

    private static func fingerprint(of payload: RemoteFinanceGroupCategory) -> String {
        ShoppingSyncFingerprint.digest([payload.groupID.uuidString, payload.name, payload.emoji, String(payload.sortOrder)])
    }

    private static func payload(of category: FinanceGroupCategory) -> RemoteFinanceGroupCategory {
        RemoteFinanceGroupCategory(
            id: category.id, groupID: category.groupID, name: category.name, emoji: category.emoji,
            sortOrder: category.sortOrder, createdAt: category.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    private static func fingerprint(of attachment: FinanceGroupAttachment) -> String {
        ShoppingSyncFingerprint.digest([
            attachment.transactionID.uuidString, attachment.groupID.uuidString,
            attachment.fileName, attachment.typeIdentifier, moment(attachment.createdAt)
        ])
    }

    private static func fingerprint(of payload: RemoteFinanceGroupAttachment) -> String {
        ShoppingSyncFingerprint.digest([
            payload.transactionID.uuidString, payload.groupID.uuidString,
            payload.fileName, payload.typeIdentifier, moment(payload.createdAt)
        ])
    }

    private static func payload(of attachment: FinanceGroupAttachment) -> RemoteFinanceGroupAttachment {
        RemoteFinanceGroupAttachment(
            id: attachment.id, transactionID: attachment.transactionID, groupID: attachment.groupID,
            createdBy: attachment.createdBy, fileName: attachment.fileName, typeIdentifier: attachment.typeIdentifier,
            storagePath: attachment.remoteStoragePath, createdAt: attachment.createdAt, updatedAt: Date(), deletedAt: nil
        )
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
            notes: transaction.notes, mentionedUserIDs: transaction.mentionedUserIDs,
            createdAt: transaction.createdAt, updatedAt: Date(), deletedAt: nil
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
