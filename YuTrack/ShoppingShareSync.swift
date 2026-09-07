import CloudKit
import Foundation
import SwiftData

nonisolated final class ShoppingShareSyncDelegate: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await ShoppingShareSyncService.shared.handle(event, in: syncEngine)
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = await ShoppingShareSyncService.shared.pendingChanges(matching: context, in: syncEngine)
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            await ShoppingShareSyncService.shared.record(for: recordID)
        }
    }
}

// Der Abgleich geteilter Listen laeuft bewusst neben SwiftData her und nicht durch dessen
// CloudKit-Spiegel: SwiftData kennt bis iOS 26.5 keine CKShare. Jede geteilte Liste bekommt
// deshalb eine eigene Zone in der privaten Datenbank des Eigentuemers, die als Ganzes geteilt
// wird; die Teilnehmer sehen sie in ihrer geteilten Datenbank. Zwei CKSyncEngines -- eine je
// Datenbank -- halten beide Richtungen mit dem lokalen SwiftData-Bestand zusammen.
@MainActor
final class ShoppingShareSyncService {
    static let shared = ShoppingShareSyncService()

    private let store = ShoppingShareStore()
    private let syncDelegate = ShoppingShareSyncDelegate()
    private var engines: [CKDatabase.Scope: CKSyncEngine] = [:]
    private var pushTask: Task<Void, Never>?
    private var isApplyingRemoteChanges = false
    private var didStartObservingSaves = false
    private var reportedStalledZones: Set<String> = []
    private var reportedCreatorKeys: Set<String> = []
    private var cachedCurrentUserRecordName: String?

    private init() {}

    var container: CKContainer {
        CKContainer(identifier: YuTrackModelContainer.sharingCloudKitContainerIdentifier)
    }

    // Synchron und ohne Seiteneffekt -- fuer Stellen wie eine View-Body-Berechnung, die nicht
    // awaiten koennen. Liefert `nil`, solange die erste Aufloesung noch nicht durch ist; eine
    // View, die vorher `currentUserRecordName()` angestossen hat, bekommt den Wert trotzdem
    // mit, sobald er da ist -- ohne eine eigene, potenziell veraltete `@State`-Kopie.
    var cachedCurrentUserRecordNameIfKnown: String? {
        cachedCurrentUserRecordName
    }

    func currentUserRecordName() async -> String? {
        if let cached = cachedCurrentUserRecordName { return cached }
        guard let recordID = try? await container.userRecordID() else { return nil }
        cachedCurrentUserRecordName = recordID.recordName
        return recordID.recordName
    }

    func displayName(forUserRecordName recordName: String, in list: ShoppingList) -> String? {
        guard let state = store.zoneState(forListID: list.id) else { return nil }
        return state.participantDisplayNames[recordName]
    }

    func participantProfile(forUserRecordName recordName: String, in list: ShoppingList) -> ShoppingParticipantProfile? {
        store.zoneState(forListID: list.id)?.participantProfiles[recordName]
    }

    private var context: ModelContext {
        YuTrackModelContainer.shared.mainContext
    }

    var hasSharedLists: Bool {
        !store.zones.isEmpty
    }

    func flushPersistedState() {
        store.flush()
    }

    func start() {
        log("Start, Container \(YuTrackModelContainer.sharingCloudKitContainerIdentifier)")
        observeLocalSaves()
        Task { await startEngines() }
        // Fruehzeitig ausloesen statt erst zu warten, bis irgendeine View sie braucht --
        // sonst fehlt sie beim allerersten Push nach dem Start, und das eigene Profil zieht
        // erst eine Sync-Runde spaeter nach.
        Task {
            _ = await currentUserRecordName()
            await adoptOwnDisplayNameIfPossible()
            requestPush("eigene Nutzer-Kennung aufgeloest")
        }
    }

    // Der einzige nicht abgekuendigte Weg, ueber den CloudKit den eigenen Namen vielleicht doch
    // herausgibt: sich selbst als Freigabe-Teilnehmer nachschlagen. Die frueheren Wege
    // (`discoverUserIdentity`, `userDiscoverability`) sind seit iOS 17 abgekuendigt, und die
    // "Meine Karte" der Kontakte gibt es nur auf macOS. Klappt es nicht, bleibt es beim
    // selbst eingetragenen Namen -- deshalb wird hier nichts ueberschrieben, nur eine Luecke
    // gefuellt.
    private func adoptOwnDisplayNameIfPossible() async {
        let settings = ensureShareAvatarColorSlot()
        guard settings.shareDisplayNameForAvatar == nil else { return }
        guard let recordID = try? await container.userRecordID() else { return }

        let results = try? await container.shareParticipants(forUserRecordIDs: [recordID])
        guard let participant = try? results?[recordID]?.get(),
              let name = ShoppingShareParticipantFormatter.name(of: participant.userIdentity) else {
            log("Eigener Name: iCloud gibt ihn nicht heraus -- bleibt beim Eintrag in den Einstellungen")
            return
        }

        settings.shareDisplayName = name
        try? context.save()
        log("Eigener Name von iCloud uebernommen: \(name)")
    }

    func syncNow() {
        // Auch hier zuerst aus SwiftData nachziehen: der gemerkte Zonenstand ist eine reine
        // Beschleunigung und kann fehlen (geloescht, Version gewechselt, Start abgebrochen).
        // Ohne diesen Schritt haette ein leerer Stand bedeutet, dass "Aktualisieren" wortlos
        // nichts tut -- die Freigabe steht dann in SwiftData, aber der Abgleich kennt sie nicht.
        adoptSharedListsFromLocalStore()
        guard hasSharedLists else { return }
        enqueueLocalChanges()
        for engine in engines.values {
            requestSync(for: engine, fetchingFirst: true)
        }
        Task { await reconcileAllZones() }
    }

    // Die Engine liefert nur, was ihr Änderungs-Token noch nicht kennt. Steht das Token
    // falsch -- und ohne Push-Zustellung steht es leicht falsch --, bleibt eine Zone
    // stumm, obwohl der Server die Datensaetze laengst hat. Eine Einkaufsliste ist klein
    // genug, um sie bei jedem ausdruecklichen Abgleich einmal ganz zu lesen; das ist der
    // Boden, auf den der Abgleich faellt, wenn die Engine nichts meldet.
    private func reconcileAllZones() async {
        for state in store.zones {
            await reconcile(state)
        }
    }

    private func reconcile(_ state: ShoppingShareZoneState) async {
        let database = state.isOwnedByCurrentUser ? container.privateCloudDatabase : container.sharedCloudDatabase
        var records: [CKRecord] = []
        var token: CKServerChangeToken?

        do {
            while true {
                let result = try await database.recordZoneChanges(inZoneWith: state.zoneID, since: token)
                for (_, modificationResult) in result.modificationResultsByID {
                    guard let modification = try? modificationResult.get() else { continue }
                    records.append(modification.record)
                }
                token = result.changeToken
                guard result.moreComing else { break }
            }
        } catch {
            log("Vollabgleich \(state.zoneName.suffix(8)) fehlgeschlagen: \(error.localizedDescription)")
            return
        }

        guard !records.isEmpty else { return }
        applyReconciled(records, zoneName: state.zoneName)
    }

    private func applyReconciled(_ records: [CKRecord], zoneName: String) {
        isApplyingRemoteChanges = true
        var zones = store.zones
        for record in listRecordsFirst(records) {
            apply(record, zones: &zones)
        }
        try? context.save()
        store.replaceZoneStates(zones)
        isApplyingRemoteChanges = false

        log("Vollabgleich \(zoneName.suffix(8)): \(records.count) Datensaetze gelesen")
        YuTrackWidgetSnapshotWriter.refreshSoon(in: context)
    }

    // CKSyncEngine bricht die App ab, wenn `fetchChanges`/`sendChanges` aus einer
    // Delegate-Rueckmeldung heraus abgewartet wird -- sonst kann es die Reihenfolge seiner
    // Callbacks nicht mehr garantieren. Ein gewoehnliches `Task { }` genuegt dagegen nicht:
    // es erbt die Task-Locals, an denen die Engine den Delegate-Kontext erkennt. Nur
    // `Task.detached` uebernimmt sie nicht. Jeder Anstoss geht deshalb hier durch --
    // `requestPush` wird unter anderem aus `handle(_:in:)` heraus aufgerufen.
    private func requestSync(for engine: CKSyncEngine, fetchingFirst: Bool = false) {
        let scope = engine.database.databaseScope == .private ? "privat" : "geteilt"
        Task.detached {
            if fetchingFirst {
                do {
                    try await engine.fetchChanges()
                } catch {
                    await self.log("Lesen (\(scope)) fehlgeschlagen: \(error.localizedDescription)")
                }
            }
            do {
                try await engine.sendChanges()
            } catch {
                await self.log("Senden (\(scope)) fehlgeschlagen: \(error.localizedDescription)")
            }
        }
    }

    func log(_ message: String) {
        print("[YuTrack] Freigabe: \(message)")
    }

    // Der Kontostatus wird nur noch berichtet, nicht mehr abgewartet. Vorher hing der
    // gesamte Abgleich an diesem einen `await`: kam es nicht zurueck, startete keine Engine,
    // und es gab nicht einmal eine Logzeile, an der man das gesehen haette. Die Engines
    // kommen mit einem fehlenden Account selbst zurecht -- sie melden ihn als
    // `accountChange`.
    private func startEngines() async {
        adoptSharedListsFromLocalStore()

        engine(for: .shared)
        if store.zones.contains(where: \.isOwnedByCurrentUser) {
            engine(for: .private)
        }
        log("\(store.zones.count) Zone(n): \(store.zones.map { "\($0.zoneName.suffix(8))/\($0.isOwnedByCurrentUser ? "eigen" : "fremd")" }.joined(separator: ", "))")

        enqueueLocalChanges()
        for engine in engines.values {
            requestSync(for: engine, fetchingFirst: true)
        }

        let status = try? await container.accountStatus()
        if status != .available {
            log("Achtung: iCloud-Status \(String(describing: status))")
        }
    }

    @discardableResult
    func engine(for scope: CKDatabase.Scope) -> CKSyncEngine {
        if let existing = engines[scope] { return existing }

        let database = scope == .private ? container.privateCloudDatabase : container.sharedCloudDatabase
        var configuration = CKSyncEngine.Configuration(
            database: database,
            stateSerialization: store.engineState(for: scope),
            delegate: syncDelegate
        )
        configuration.automaticallySync = true

        let engine = CKSyncEngine(configuration)
        engines[scope] = engine
        return engine
    }

    // Die Zone gehoert zu einer Liste, die auch ueber den SwiftData-Abgleich auf anderen
    // Geraeten landet -- dort fehlt der lokale Zonenstand. Ohne diesen Schritt wuesste das
    // zweite Geraet des Eigentuemers nichts von der Freigabe.
    private func adoptSharedListsFromLocalStore() {
        let lists = allLists()
        var adopted = 0
        for list in lists {
            guard let zoneID = list.shareZoneID, store.zoneState(for: zoneID) == nil else { continue }
            store.upsert(
                ShoppingShareZoneState(
                    listID: list.id,
                    zoneName: zoneID.zoneName,
                    ownerName: zoneID.ownerName,
                    isOwnedByCurrentUser: list.isSharedByMe
                )
            )
            adopted += 1
        }
        if adopted > 0 {
            log("\(adopted) Freigabe(n) aus dem lokalen Bestand uebernommen")
        }
    }

    func registerOwnedZone(listID: UUID, zoneID: CKRecordZone.ID) {
        store.upsert(
            ShoppingShareZoneState(
                listID: listID,
                zoneName: zoneID.zoneName,
                ownerName: zoneID.ownerName,
                isOwnedByCurrentUser: true,
                hasFetchedRemoteState: true
            )
        )
        engine(for: .private)
        requestPush()
    }

    func registerSharedZone(listID: UUID, zoneID: CKRecordZone.ID, ownerDisplayName: String? = nil) {
        var state = store.zoneState(for: zoneID) ?? ShoppingShareZoneState(
            listID: listID,
            zoneName: zoneID.zoneName,
            ownerName: zoneID.ownerName,
            isOwnedByCurrentUser: false
        )
        if let ownerDisplayName, !ownerDisplayName.isEmpty {
            state.ownerDisplayName = ownerDisplayName
            list(withID: listID)?.shareOwnerDisplayName = ownerDisplayName
        }
        store.upsert(state)
        engine(for: .shared)
    }

    func forgetZone(_ zoneID: CKRecordZone.ID) {
        store.removeZoneState(zoneID)
        for engine in engines.values {
            let pendingToRemove = engine.state.pendingRecordZoneChanges.filter { change in
                switch change {
                case .saveRecord(let recordID), .deleteRecord(let recordID):
                    return recordID.zoneID.zoneName == zoneID.zoneName
                @unknown default:
                    return false
                }
            }
            if !pendingToRemove.isEmpty {
                engine.state.remove(pendingRecordZoneChanges: pendingToRemove)
            }
        }
    }

    // MARK: - Lokale Aenderungen einsammeln

    private func observeLocalSaves() {
        guard !didStartObservingSaves else { return }
        didStartObservingSaves = true

        NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: nil
        ) { _ in
            Task { @MainActor in
                ShoppingShareSyncService.shared.requestPush("gespeichert")
            }
        }
    }

    func requestPush(_ reason: String = "gespeichert") {
        guard !isApplyingRemoteChanges, hasSharedLists else { return }
        log("Anstoss: \(reason)")
        pushTask?.cancel()
        pushTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            // Sichern, bevor der Soll-Stand gebildet wird: die Einkaufsliste fuegt Artikel
            // ein und ueberlaesst das Sichern der Autosave. Laeuft die erst spaeter, kennt
            // der Fetch den neuen Artikel noch nicht und der Push bliebe leer.
            try? self.context.save()
            self.enqueueLocalChanges()
            for engine in self.engines.values {
                self.requestSync(for: engine)
            }
        }
    }

    private func enqueueLocalChanges() {
        // Einmal je Aufruf statt je Zone: `ensureShareAvatarColorSlot` fetcht sonst bei jeder
        // geteilten Liste erneut dieselben Einstellungen.
        let ownProfile = ownProfilePayload()

        for state in store.zones {
            guard state.hasFetchedRemoteState else {
                reportStall(state, reason: "noch nicht gelesen")
                continue
            }
            guard let list = list(withID: state.listID) else {
                reportStall(state, reason: "Liste lokal nicht gefunden")
                continue
            }
            guard !list.isReadOnlyShare else {
                reportStall(state, reason: "nur lesend")
                continue
            }

            let items = items(of: list)
            var desired: [String: String] = [:]

            // Name und Layout gehoeren dem Eigentuemer der Liste. Ein Teilnehmer traegt den
            // zuletzt empfangenen Stand unveraendert wieder ein -- dann plant der Vergleich
            // weder ein Senden noch ein Loeschen fuer diesen Datensatz.
            if list.isSharedByMe {
                desired[state.listID.uuidString] = listPayload(for: list).fingerprint
            } else if let known = state.recordFingerprints[state.listID.uuidString] {
                desired[state.listID.uuidString] = known
            }

            for item in items {
                desired[item.id.uuidString] = itemPayload(for: item, listID: list.id).fingerprint
            }

            if let ownProfile {
                desired[ShoppingShareRecords.profileRecordName(forUserRecordName: ownProfile.userRecordName)] = ownProfile.fingerprint
            }

            let plan = ShoppingShareRecords.plan(desired: desired, known: state.recordFingerprints)
            guard !plan.isEmpty else { continue }
            log("Zone \(state.zoneName.suffix(8))/\(state.isOwnedByCurrentUser ? "eigen" : "fremd"): \(items.count) Artikel lokal, \(plan.recordNamesToSave.count) zu senden, \(plan.recordNamesToDelete.count) zu loeschen")

            let pending =
                plan.recordNamesToSave.map {
                    CKSyncEngine.PendingRecordZoneChange.saveRecord(CKRecord.ID(recordName: $0, zoneID: state.zoneID))
                }
                + plan.recordNamesToDelete.map {
                    CKSyncEngine.PendingRecordZoneChange.deleteRecord(CKRecord.ID(recordName: $0, zoneID: state.zoneID))
                }
            engine(for: state.databaseScope).state.add(pendingRecordZoneChanges: pending)
        }
    }

    private func reportStall(_ state: ShoppingShareZoneState, reason: String) {
        guard reportedStalledZones.insert("\(state.zoneName)|\(reason)").inserted else { return }
        log("Zone \(state.zoneName.suffix(8)) sendet nicht: \(reason)")
    }

    func pendingChanges(
        matching context: CKSyncEngine.SendChangesContext,
        in engine: CKSyncEngine
    ) -> [CKSyncEngine.PendingRecordZoneChange] {
        engine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
    }

    func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard let state = store.zoneState(for: recordID.zoneID) else { return nil }
        let existing = state.recordSystemFields[recordID.recordName].flatMap(ShoppingShareSystemFields.decode)

        if recordID.recordName == state.listID.uuidString {
            guard let list = list(withID: state.listID) else { return nil }
            let record = existing ?? CKRecord(recordType: ShoppingShareRecords.listRecordType, recordID: recordID)
            ShoppingShareRecords.apply(listPayload(for: list), to: record)
            return record
        }

        if let profile = ownProfilePayload(),
           recordID.recordName == ShoppingShareRecords.profileRecordName(forUserRecordName: profile.userRecordName) {
            let record = existing ?? CKRecord(recordType: ShoppingShareRecords.profileRecordType, recordID: recordID)
            ShoppingShareRecords.apply(profile, to: record)
            return record
        }

        // Ein Artikel, der inzwischen in einer anderen Liste haengt, gehoert nicht mehr in
        // diese Zone. Nichts zu liefern nimmt ihn aus dem Stapel; geloescht wird er im
        // naechsten Durchlauf ueber den Abgleich der Fingerabdruecke.
        guard let itemID = UUID(uuidString: recordID.recordName),
              let list = list(withID: state.listID),
              let item = item(withID: itemID, in: list),
              let listID = item.list?.id,
              listID == state.listID else { return nil }
        let record = existing ?? CKRecord(recordType: ShoppingShareRecords.itemRecordType, recordID: recordID)
        ShoppingShareRecords.apply(itemPayload(for: item, listID: listID), to: record)
        return record
    }

    // MARK: - Ereignisse

    func handle(_ event: CKSyncEngine.Event, in engine: CKSyncEngine) {
        let scope = engine.database.databaseScope

        switch event {
        case .stateUpdate(let update):
            store.saveEngineState(update.stateSerialization, for: scope)
        case .accountChange(let change):
            handleAccountChange(change)
        case .fetchedDatabaseChanges(let changes):
            handleFetchedDatabaseChanges(changes, scope: scope)
        case .fetchedRecordZoneChanges(let changes):
            applyFetchedRecordZoneChanges(changes)
        case .sentRecordZoneChanges(let sent):
            handleSentRecordZoneChanges(sent, in: engine)
        case .didFetchRecordZoneChanges(let fetched):
            markFetched(fetched.zoneID, error: fetched.error)
        case .didFetchChanges:
            log("Lesedurchlauf beendet (\(scope == .private ? "privat" : "geteilt"))")
            markScopeFetched(scope)
        default:
            break
        }
    }

    // Die Freigabe darf nicht daran haengen, dass ausgerechnet diese Zone in diesem Durchlauf
    // Aenderungen hatte: `didFetchRecordZoneChanges` kommt nur fuer Zonen, die der Server
    // ueberhaupt geliefert hat. Nach einem vollstaendigen Lesedurchlauf ist der Stand der
    // ganzen Datenbank bekannt -- ohne das blieb eine Zone nach einem Neustart fuer immer
    // stumm, weil sie serverseitig unveraendert war und nie erneut gemeldet wurde.
    private func markScopeFetched(_ scope: CKDatabase.Scope) {
        var zones = store.zones
        var didChange = false
        for index in zones.indices where zones[index].databaseScope == scope && !zones[index].hasFetchedRemoteState {
            zones[index].hasFetchedRemoteState = true
            didChange = true
        }
        guard didChange else { return }
        store.replaceZoneStates(zones)
        reportedStalledZones.removeAll()
        log("Senden freigegeben (\(scope == .private ? "privat" : "geteilt"))")
        requestPush("erstmals gelesen")
    }

    private func markFetched(_ zoneID: CKRecordZone.ID, error: CKError?) {
        guard error == nil, var state = store.zoneState(for: zoneID), !state.hasFetchedRemoteState else { return }
        state.hasFetchedRemoteState = true
        store.upsert(state)
        log("Zone \(zoneID.zoneName.suffix(8)) erstmals gelesen -- Senden ist jetzt frei")
        refreshShareMetadata(for: state)
        requestPush()
    }

    // Wer die Liste besitzt und was ein Teilnehmer darf, steht nur im CKShare-Datensatz. Ohne
    // diesen Abruf bliebe eine nur lesbare Liste lokal beschreibbar, und der Server wiese die
    // Aenderungen erst beim Hochladen zurueck.
    private func refreshShareMetadata(for state: ShoppingShareZoneState) {
        let database = state.isOwnedByCurrentUser ? container.privateCloudDatabase : container.sharedCloudDatabase
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: state.zoneID)

        Task {
            guard let results = try? await database.records(for: [shareID]),
                  let share = try? results[shareID]?.get() as? CKShare else { return }
            var updatedState = state
            applyShare(share, into: &updatedState)
            try? context.save()
            store.upsert(updatedState)
        }
    }

    private func handleAccountChange(_ change: CKSyncEngine.Event.AccountChange) {
        switch change.changeType {
        case .signIn:
            enqueueLocalChanges()
        case .signOut, .switchAccounts:
            for state in store.zones {
                guard let list = list(withID: state.listID) else { continue }
                list.clearShareState()
            }
            try? context.save()
            store.reset()
            engines.removeAll()
        default:
            break
        }
    }

    private func handleFetchedDatabaseChanges(
        _ changes: CKSyncEngine.Event.FetchedDatabaseChanges,
        scope: CKDatabase.Scope
    ) {
        for modification in changes.modifications {
            let zoneID = modification.zoneID
            guard let listID = ShoppingShareRecords.listID(fromZoneName: zoneID.zoneName) else { continue }
            guard store.zoneState(for: zoneID) == nil else { continue }
            store.upsert(
                ShoppingShareZoneState(
                    listID: listID,
                    zoneName: zoneID.zoneName,
                    ownerName: zoneID.ownerName,
                    isOwnedByCurrentUser: scope == .private
                )
            )
        }

        for deletion in changes.deletions {
            handleZoneRemoved(deletion.zoneID)
        }
    }

    // Verliert man den Zugriff -- der Eigentuemer entzieht ihn oder loescht die Freigabe --,
    // bleibt die lokale Kopie stehen und wird nur wieder zu einer privaten Liste. Sie zu
    // loeschen waere die einzige Stelle im Abgleich, an der Daten ohne Zutun verschwinden.
    private func handleZoneRemoved(_ zoneID: CKRecordZone.ID) {
        if let state = store.zoneState(for: zoneID), let list = list(withID: state.listID) {
            list.clearShareState()
            try? context.save()
        }
        store.removeZoneState(zoneID)
    }

    private func applyFetchedRecordZoneChanges(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) {
        log("empfangen: \(changes.modifications.count) geaendert, \(changes.deletions.count) geloescht")
        isApplyingRemoteChanges = true
        var zones = store.zones

        for record in listRecordsFirst(changes.modifications.map(\.record)) {
            apply(record, zones: &zones)
        }
        for deletion in changes.deletions {
            applyDeletion(deletion.recordID, zones: &zones)
        }

        try? context.save()
        store.replaceZoneStates(zones)
        isApplyingRemoteChanges = false

        YuTrackWidgetSnapshotWriter.refreshSoon(in: context)
    }

    // Der Listen-Datensatz traegt das Layout. Kaeme ein Artikel vorher an, wuerde er gegen
    // die alten Kategorien eingeordnet und landete in "Sonstiges".
    private func listRecordsFirst(_ records: [CKRecord]) -> [CKRecord] {
        records.filter { $0.recordType == ShoppingShareRecords.listRecordType }
            + records.filter { $0.recordType != ShoppingShareRecords.listRecordType }
    }

    private func apply(_ record: CKRecord, zones: inout [ShoppingShareZoneState]) {
        guard let index = zones.firstIndex(where: { $0.matches(record.recordID.zoneID) }) else { return }

        if let share = record as? CKShare {
            applyShare(share, into: &zones[index])
            return
        }

        if let payload = ShoppingShareRecords.listPayload(from: record) {
            let list = ensureList(for: zones[index], name: payload.name)
            if !list.isSharedByMe {
                if list.name != payload.name { list.name = payload.name }
                if list.emoji != payload.emoji { list.emoji = payload.emoji }
                applyGuestLayout(payload, to: list)
            }
            zones[index].recordSystemFields[record.recordID.recordName] = ShoppingShareSystemFields.encode(record)
            zones[index].recordFingerprints[record.recordID.recordName] = listPayload(for: list).fingerprint
            return
        }

        if let payload = ShoppingShareRecords.profilePayload(from: record) {
            zones[index].participantProfiles[payload.userRecordName] = ShoppingParticipantProfile(
                colorSlot: payload.colorSlot,
                photoData: payload.photoData,
                displayName: payload.displayName
            )
            zones[index].recordSystemFields[record.recordID.recordName] = ShoppingShareSystemFields.encode(record)
            zones[index].recordFingerprints[record.recordID.recordName] = payload.fingerprint
            return
        }

        guard let payload = ShoppingShareRecords.itemPayload(from: record),
              payload.listID == zones[index].listID else { return }

        let list = ensureList(for: zones[index], name: "")
        let item = item(withID: payload.id, in: list) ?? {
            let created = ShoppingListItem(
                name: payload.name,
                quantity: payload.quantity,
                unit: payload.unit,
                categoryName: payload.categoryName,
                isCompleted: payload.isCompleted,
                list: list,
                createdAt: payload.createdAt
            )
            created.id = payload.id
            context.insert(created)
            return created
        }()

        // Nur zuweisen, was sich wirklich unterscheidet. Der ausdrueckliche Vollabgleich liest
        // jede Zone einmal ganz und reicht auch die unveraenderten Datensaetze hier durch --
        // blind gesetzt, meldet SwiftData sie alle als Aenderung, sichert sie, stoesst darueber
        // einen Push an und laesst jede @Query-View neu rechnen. Genau das war der Ruckler beim
        // Aktualisieren, obwohl sich nichts geaendert hatte.
        let canonicalUnit = ShoppingUnit.canonical(payload.unit)
        let resolvedCategoryName = localCategoryName(for: payload, in: list)
        if item.name != payload.name { item.name = payload.name }
        if item.quantity != payload.quantity { item.quantity = payload.quantity }
        if item.unit != canonicalUnit { item.unit = canonicalUnit }
        if item.isCompleted != payload.isCompleted { item.isCompleted = payload.isCompleted }
        if item.createdAt != payload.createdAt { item.createdAt = payload.createdAt }
        if item.list?.id != list.id { item.list = list }
        if item.categoryName != resolvedCategoryName { item.categoryName = resolvedCategoryName }
        if item.addedByUserRecordName == nil {
            item.addedByUserRecordName = record.creatorUserRecordID?.recordName
        }

        zones[index].recordSystemFields[record.recordID.recordName] = ShoppingShareSystemFields.encode(record)
        zones[index].recordFingerprints[record.recordID.recordName] = itemPayload(for: item, listID: list.id).fingerprint
    }

    private func applyDeletion(_ recordID: CKRecord.ID, zones: inout [ShoppingShareZoneState]) {
        guard let index = zones.firstIndex(where: { $0.matches(recordID.zoneID) }) else { return }
        zones[index].recordFingerprints.removeValue(forKey: recordID.recordName)
        zones[index].recordSystemFields.removeValue(forKey: recordID.recordName)

        if recordID.recordName == zones[index].listID.uuidString {
            list(withID: zones[index].listID)?.clearShareState()
            return
        }

        guard let itemID = UUID(uuidString: recordID.recordName),
              let list = list(withID: zones[index].listID),
              let item = item(withID: itemID, in: list) else { return }
        context.delete(item)
    }

    private func applyShare(_ share: CKShare, into state: inout ShoppingShareZoneState) {
        updateParticipantDirectory(from: share, into: &state)

        guard let list = list(withID: state.listID) else { return }
        let participantCount = max(share.participants.count - 1, 0)
        if list.shareZoneName != state.zoneName { list.shareZoneName = state.zoneName }
        if list.shareZoneOwnerName != state.ownerName { list.shareZoneOwnerName = state.ownerName }
        if list.shareParticipantCount != participantCount { list.shareParticipantCount = participantCount }

        guard !state.isOwnedByCurrentUser else { return }
        // Nur ueberschreiben, wenn CloudKit wirklich einen Namen liefert -- sonst bliebe der
        // aus der Einladung gemerkte stehen und wuerde durch "Unbekannte Person" ersetzt.
        if let name = ShoppingShareParticipantFormatter.name(of: share.owner.userIdentity) {
            if list.shareOwnerDisplayName != name { list.shareOwnerDisplayName = name }
        } else if let remembered = state.ownerDisplayName, !remembered.isEmpty {
            if list.shareOwnerDisplayName != remembered { list.shareOwnerDisplayName = remembered }
        }
        if let permission = share.currentUserParticipant?.permission {
            let raw = ShoppingSharePermission(permission)?.rawValue
            if list.sharePermissionRaw != raw { list.sharePermissionRaw = raw }
        }
    }

    // Traegt fuer jeden Teilnehmer den Anzeigenamen ein -- Grundlage fuer die Avatare an
    // Artikelzeilen. Der eigene Zugang liefert nie Namensbestandteile (siehe
    // ShoppingShareParticipantFormatter), deshalb steht dort "Du"; das ist am Rendern
    // erkennbar, weil der Schluessel mit `currentUserRecordName` uebereinstimmt.
    // Wer ein Artikel-Datensatz laut CloudKit angelegt hat, laesst sich **nicht** zuverlaessig
    // gegen `CKContainer.userRecordID()` pruefen: in der eigenen privaten Datenbank traegt
    // `creatorUserRecordID` den Namen `__defaultOwner__` statt der echten Nutzer-Kennung, und
    // in einer geteilten Zone kann die Kennung wieder eine andere sein. Deshalb gelten alle
    // Formen, unter denen CloudKit uns kennt, als "ich" -- sonst hielt ein Geraet die eigenen
    // Artikel fuer die einer fremden Person, sobald sie einmal hochgeladen waren.
    func isCurrentUser(recordName: String?, in list: ShoppingList) -> Bool {
        guard let recordName else { return true }
        // `__defaultOwner__` heisst "der gerade angemeldete Nutzer", nicht "der Eigentuemer
        // dieser Zone" -- CloudKit setzt es fuer *jeden*, der einen Datensatz selbst angelegt
        // hat, auch als Gast in einer fremden Zone. Belegt durch die Gegenprobe: Artikel des
        // Gastgebers tragen auf dem Geraet eines Gastes dessen echte Kennung, nicht diesen
        // Namen. Frueher war das hier auf eigene Zonen eingeschraenkt -- damit kippte beim
        // Gast jeder selbst angelegte Artikel nach dem Hochladen auf eine fremde Person.
        if recordName == CKCurrentUserDefaultName { return true }
        if recordName == cachedCurrentUserRecordName { return true }
        if let state = store.zoneState(forListID: list.id), recordName == state.myParticipantRecordName {
            return true
        }
        return false
    }

    private func updateParticipantDirectory(from share: CKShare, into state: inout ShoppingShareZoneState) {
        if let mine = share.currentUserParticipant?.userIdentity.userRecordID?.recordName {
            state.myParticipantRecordName = mine
        }

        for participant in share.participants {
            guard let recordName = participant.userIdentity.userRecordID?.recordName else { continue }
            if let name = ShoppingShareParticipantFormatter.name(of: participant.userIdentity) {
                state.participantDisplayNames[recordName] = name
            } else if participant.role == .owner, let remembered = state.ownerDisplayName, !remembered.isEmpty {
                // CloudKit liefert fuer den Eigentuemer -- wie fuer den eigenen Zugang -- so gut
                // wie nie Namensbestandteile ueber `share.participants`. Ohne diesen Rueckfall
                // blieb sein Eintrag im Verzeichnis leer, und Artikel, die er anlegt, zeigten
                // bei den Teilnehmern "Unbekannt" statt seines Namens.
                state.participantDisplayNames[recordName] = remembered
            }
        }
    }

    private func handleSentRecordZoneChanges(
        _ sent: CKSyncEngine.Event.SentRecordZoneChanges,
        in engine: CKSyncEngine
    ) {
        if !sent.savedRecords.isEmpty || !sent.deletedRecordIDs.isEmpty || !sent.failedRecordSaves.isEmpty {
            log("gesendet: \(sent.savedRecords.count) gesichert, \(sent.deletedRecordIDs.count) geloescht, \(sent.failedRecordSaves.count) fehlgeschlagen")
        }
        var zones = store.zones

        for record in sent.savedRecords {
            guard let index = zones.firstIndex(where: { $0.matches(record.recordID.zoneID) }) else { continue }
            zones[index].recordSystemFields[record.recordID.recordName] = ShoppingShareSystemFields.encode(record)
            zones[index].recordFingerprints[record.recordID.recordName] = localFingerprint(
                forRecordName: record.recordID.recordName,
                in: zones[index]
            )
            markCreatorIfNeeded(record, zone: zones[index])
        }

        for recordID in sent.deletedRecordIDs {
            guard let index = zones.firstIndex(where: { $0.matches(recordID.zoneID) }) else { continue }
            zones[index].recordFingerprints.removeValue(forKey: recordID.recordName)
            zones[index].recordSystemFields.removeValue(forKey: recordID.recordName)
        }

        store.replaceZoneStates(zones)
        try? context.save()

        for failure in sent.failedRecordSaves {
            handleFailedSave(failure, in: engine)
        }
    }

    // Ein selbst angelegter Artikel traegt erst nach dem ersten erfolgreichen Senden einen
    // `creatorUserRecordID` -- lokal, vor dem Senden, kennt CloudKit ihn noch nicht.
    private func markCreatorIfNeeded(_ record: CKRecord, zone: ShoppingShareZoneState) {
        guard record.recordType == ShoppingShareRecords.itemRecordType,
              let creatorRecordName = record.creatorUserRecordID?.recordName,
              let itemID = UUID(uuidString: record.recordID.recordName),
              let list = list(withID: zone.listID),
              let item = item(withID: itemID, in: list),
              item.addedByUserRecordName == nil else { return }
        item.addedByUserRecordName = creatorRecordName
        reportCreatorKey(creatorRecordName, zone: zone)
    }

    private func reportCreatorKey(_ creatorRecordName: String, zone: ShoppingShareZoneState) {
        guard reportedCreatorKeys.insert(creatorRecordName).inserted else { return }
        log("Ersteller laut CloudKit: \(creatorRecordName.suffix(8)) -- eigene Kennung: \(cachedCurrentUserRecordName?.suffix(8) ?? "unbekannt"), in dieser Zone: \(zone.myParticipantRecordName?.suffix(8) ?? "unbekannt")")
    }

    private func handleFailedSave(
        _ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave,
        in engine: CKSyncEngine
    ) {
        let recordID = failure.record.recordID

        log("Senden fehlgeschlagen (\(failure.error.code.rawValue)): \(failure.error.localizedDescription)")

        switch failure.error.code {
        case .serverRecordChanged:
            // Der Server gewinnt: seinen Stand uebernehmen, statt ihn zu ueberschreiben.
            guard let serverRecord = failure.error.serverRecord else { return }
            isApplyingRemoteChanges = true
            var zones = store.zones
            apply(serverRecord, zones: &zones)
            try? context.save()
            store.replaceZoneStates(zones)
            isApplyingRemoteChanges = false
        case .zoneNotFound, .userDeletedZone:
            engine.state.remove(pendingRecordZoneChanges: [
                .saveRecord(recordID),
                .deleteRecord(recordID)
            ])
            handleZoneRemoved(recordID.zoneID)
        case .networkFailure, .networkUnavailable, .serviceUnavailable, .zoneBusy, .requestRateLimited, .notAuthenticated:
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
        default:
            break
        }
    }

    // MARK: - SwiftData-Zugriffe

    private func allLists() -> [ShoppingList] {
        (try? context.fetch(FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    private func list(withID id: UUID) -> ShoppingList? {
        allLists().first { $0.id == id }
    }

    // Bewusst ueber einen Fetch und nicht ueber `list.itemsValue`: die to-many-Beziehung
    // fuehrt frisch eingefuegte Artikel nicht zuverlaessig mit, und genau die sollen gepusht
    // werden. `ShoppingListView` liest aus demselben Grund ueber `@Query` statt ueber die
    // Beziehung -- der Abgleich muss dieselbe Quelle benutzen, sonst schickt er nie etwas.
    private func allItems() -> [ShoppingListItem] {
        (try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
    }

    private func items(of list: ShoppingList) -> [ShoppingListItem] {
        let listID = list.id
        return allItems().filter { $0.list?.id == listID }
    }

    private func item(withID id: UUID, in list: ShoppingList? = nil) -> ShoppingListItem? {
        if let list, let match = items(of: list).first(where: { $0.id == id }) {
            return match
        }
        return allItems().first { $0.id == id }
    }

    private func ensureList(for state: ShoppingShareZoneState, name: String) -> ShoppingList {
        let lists = allLists()
        if let existing = lists.first(where: { $0.id == state.listID || $0.shareZoneName == state.zoneName }) {
            if existing.shareZoneName == nil {
                existing.shareZoneName = state.zoneName
            }
            existing.shareZoneOwnerName = state.ownerName
            if state.isOwnedByCurrentUser {
                existing.isShareOwner = true
            }
            if existing.shareOwnerDisplayName == nil, let ownerDisplayName = state.ownerDisplayName {
                existing.shareOwnerDisplayName = ownerDisplayName
            }
            if !name.isEmpty && !existing.isShareOwner {
                existing.name = name
            }
            return existing
        }

        let list = ShoppingList(
            name: name.isEmpty ? String(localized: "Geteilte Liste") : name,
            layout: defaultLayout()
        )
        list.id = state.listID
        list.shareZoneName = state.zoneName
        list.shareZoneOwnerName = state.ownerName
        list.isShareOwner = state.isOwnedByCurrentUser
        list.shareOwnerDisplayName = state.ownerDisplayName
        list.sharePermissionRaw = ShoppingSharePermission.readWrite.rawValue
        context.insert(list)
        return list
    }

    // Das Layout des Eigentuemers wird als eigenes Layout gefuehrt, das nur an dieser Liste
    // haengt (`sharedFromListID`). Es taucht in keiner Layout-Uebersicht auf und wird hier
    // nicht bearbeitet -- Aenderungen kommen ausschliesslich vom Eigentuemer.
    private func applyGuestLayout(_ payload: ShoppingShareRecords.ListPayload, to list: ShoppingList) {
        guard !payload.layoutCategories.isEmpty || !payload.layoutName.isEmpty else { return }

        let listID = list.id
        let existing = (try? context.fetch(FetchDescriptor<ShoppingLayout>()))?
            .first { $0.sharedFromListID == listID }

        let layout: ShoppingLayout
        if let existing {
            layout = existing
        } else {
            layout = ShoppingLayout(name: payload.layoutName)
            layout.sharedFromListID = listID
            context.insert(layout)
        }

        if layout.name != payload.layoutName { layout.name = payload.layoutName }
        syncCategories(of: layout, to: payload.layoutCategories)

        if !list.hasCustomLayoutChoice, list.layout?.id != layout.id {
            list.layout = layout
        }
    }

    private func syncCategories(of layout: ShoppingLayout, to names: [String]) {
        var remaining = layout.categories
        for (index, name) in names.enumerated() {
            if let matchIndex = remaining.firstIndex(where: { $0.name == name }) {
                let category = remaining.remove(at: matchIndex)
                if category.sortOrder != index { category.sortOrder = index }
            } else {
                context.insert(ShoppingCategory(name: name, sortOrder: index, layout: layout))
            }
        }
        for orphan in remaining {
            context.delete(orphan)
        }
    }

    private func defaultLayout() -> ShoppingLayout? {
        let layouts = (try? context.fetch(
            FetchDescriptor<ShoppingLayout>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? []
        if let first = layouts.first { return first }
        return ShoppingDefaultsResolver.resolveDefaultList(in: context).layout
    }

    // Die Kategorie eines Artikels gilt nur innerhalb eines Layouts. Kennt das eigene Layout
    // den Namen nicht, wird lokal neu eingeordnet statt eine fremde Kategorie anzulegen.
    private func localCategoryName(for payload: ShoppingShareRecords.ItemPayload, in list: ShoppingList) -> String {
        let categoryNames = (list.layout?.categories ?? []).map(\.name)
        if categoryNames.contains(payload.categoryName) { return payload.categoryName }
        guard !categoryNames.isEmpty else { return payload.categoryName }

        let rules = list.layout?.rules ?? []
        return ShoppingCategoryResolver.resolveSynchronously(
            itemName: payload.name,
            categoryNames: categoryNames,
            existingItems: items(of: list),
            categoryRules: rules
        ).categoryName
    }

    private func localFingerprint(forRecordName recordName: String, in state: ShoppingShareZoneState) -> String? {
        if recordName == state.listID.uuidString {
            return list(withID: state.listID).map { listPayload(for: $0).fingerprint }
        }

        // Ohne diesen Zweig fiel der Profil-Datensatz nach jedem Senden aus den gemerkten
        // Fingerabdruecken heraus (`nil` loescht den Schluessel) -- der naechste Vergleich
        // hielt ihn fuer neu und lud ihn samt Foto erneut hoch, Zyklus fuer Zyklus.
        if let profile = ownProfilePayload(),
           recordName == ShoppingShareRecords.profileRecordName(forUserRecordName: profile.userRecordName) {
            return profile.fingerprint
        }

        guard let itemID = UUID(uuidString: recordName),
              let list = list(withID: state.listID),
              let item = item(withID: itemID, in: list),
              let listID = item.list?.id,
              listID == state.listID else { return nil }
        return itemPayload(for: item, listID: listID).fingerprint
    }

    // Wird nur gebaut, wenn die eigene Nutzer-Kennung schon aufgeloest ist (`currentUserRecordName`
    // laeuft asynchron und ist beim allerersten Push oft noch nicht bekannt) -- dann bleibt das
    // eigene Profil in diesem Durchlauf einfach aus und zieht beim naechsten Push nach.
    private func ownProfilePayload() -> ShoppingShareRecords.ProfilePayload? {
        guard let recordName = cachedCurrentUserRecordName else { return nil }
        let settings = ensureShareAvatarColorSlot()
        return ShoppingShareRecords.ProfilePayload(
            userRecordName: recordName,
            displayName: settings.shareDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            colorSlot: settings.shareAvatarColorSlot ?? 0,
            photoData: settings.shareAvatarPhotoData
        )
    }

    // Der Slot wird beim ersten Bedarf zufaellig belegt, nicht schon beim App-Start -- wer nie
    // eine Liste teilt, bekommt nie einen zugewiesen und die Einstellungen zeigen frei
    // waehlbar "keine Wahl getroffen" statt einer bereits verbrauchten Zufallsfarbe.
    @discardableResult
    private func ensureShareAvatarColorSlot() -> UserSettings {
        let settings = (try? context.fetch(
            FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        ))?.first ?? {
            let created = UserSettings()
            context.insert(created)
            return created
        }()

        if settings.shareAvatarColorSlot == nil {
            settings.shareAvatarColorSlot = ShoppingParticipantColorSlot.randomSlot()
            try? context.save()
        }
        return settings
    }

    private func listPayload(for list: ShoppingList) -> ShoppingShareRecords.ListPayload {
        let layout = list.layout
        return ShoppingShareRecords.ListPayload(
            id: list.id,
            name: list.name,
            emoji: list.emoji,
            layoutName: layout?.name ?? "",
            layoutCategories: (layout?.categories ?? [])
                .sorted { $0.sortOrder < $1.sortOrder }
                .map(\.name)
        )
    }

    private func itemPayload(for item: ShoppingListItem, listID: UUID) -> ShoppingShareRecords.ItemPayload {
        ShoppingShareRecords.ItemPayload(
            id: item.id,
            listID: listID,
            name: item.name,
            quantity: item.quantity,
            unit: item.unit,
            categoryName: item.categoryName,
            isCompleted: item.isCompleted,
            createdAt: item.createdAt
        )
    }
}
