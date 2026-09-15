import Foundation
import SwiftData

// Der Abgleich zwischen dem lokalen Speicher und dem Server. Er laeuft **nach** der Eingabe, nie
// davor: geschrieben wird weiterhin sofort in SwiftData, sonst waere die Bediengeschwindigkeit
// dahin, um die es in dieser App zuerst geht.
@MainActor
final class ShoppingSyncEngine {
    static let shared = ShoppingSyncEngine()

    private let backend: BackendEnvironment
    private var isRunning = false
    // Damit ein fehlgeschlagener Abgleich nicht nur im Log steht: die Freigabe zeigt ihn an,
    // wenn das Einladen daran scheitert.
    private(set) var lastFailure: String? {
        didSet { if lastFailure != nil { failureCount += 1 } }
    }
    private var failureCount = 0
    private var liveUpdates: Task<Void, Never>?
    private var tally = (pushed: 0, removed: 0)
    // Getrennt fuer Takt und Hochladen: der Takt merkt sich dazu den Stand des Servers, das
    // Hochladen nur, was hier seit dem letzten Mal gespeichert wurde.
    private var passMarks = SyncPassMarks()
    private var pushMarks = SyncPassMarks()
    private let imageDigests = BlobDigestCache()
    // Die Bilder der anderen, gemerkt mit dem Stand ihres Profils: geholt wird nur noch, wenn
    // sich die Zeile geaendert hat -- vorher kam jedes Bild bei jedem Takt aufs Neue herunter.
    private var memberPhotos: [UUID: (updatedAt: Date, data: Data)] = [:]

    // Wie oft nachgesehen wird, solange die App vorn ist. Fremde Aenderungen kommen sonst gar
    // nicht an: der eigene Abgleich laeuft nur, wenn man selbst etwas tut.
    static let liveInterval: Duration = .seconds(8)
    static let busyRetryInterval: Duration = .seconds(1)
    static let busyRetries = 5

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }


    // Solange die App vorn ist, wird regelmaessig nachgefragt. Das ist kein Push, sondern ein
    // kurzes Intervall -- fuer eine Einkaufsliste zu zweit reicht das, und es haelt die
    // Abhaengigkeiten klein. Ein echter Draht (Supabase Realtime, WebSocket) waere die naechste
    // Stufe; er lohnt sich, sobald mehr Bereiche als der Einkauf daran haengen.
    // Angestossen wird er **vor** allem, was warten kann: frueher stand der Aufruf am Ende einer
    // Kette von `await`s in einem `.task`, und `.task` bricht ab, sobald seine Ansicht
    // verschwindet -- wer in dieser Zeit den Tab wechselte, bekam nie einen Takt. Der Aufruf ist
    // absichtlich mehrfach ungefaehrlich.
    func startLiveUpdates(in modelContext: ModelContext) {
        guard liveUpdates == nil else { return }

        liveUpdates = Task { [weak self] in
            defer { self?.liveUpdates = nil }

            while !Task.isCancelled {
                try? await Task.sleep(for: Self.liveInterval)
                guard !Task.isCancelled else { return }

                // Ein Tick, der auf einen laufenden Upload trifft, faellt sonst ganz aus, und die
                // naechste Gelegenheit kaeme erst acht Sekunden spaeter. Weil jede Speicherung
                // einen Upload anstoesst, traf das beim Tippen oft genug, um wie "kommt nicht an"
                // auszusehen. Deshalb kurz warten statt das Intervall zu verschenken.
                // Begrenzt, damit ein Abgleich, der aus welchem Grund auch immer nicht
                // zurueckkehrt, nicht die Finanzen und Kalorien unter sich begraebt.
                for _ in 0..<Self.busyRetries {
                    if await self?.syncIfPossible(in: modelContext) != false { break }
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(for: Self.busyRetryInterval)
                }

                // Die Finanzen laufen mit: sonst kommt eine Buchung vom anderen Geraet erst beim
                // naechsten Wechsel in den Vordergrund an -- auf einem offen liegenden Geraet also
                // gar nicht.
                await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
                await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)
            }
        }
    }

    func stopLiveUpdates() {
        liveUpdates?.cancel()
        liveUpdates = nil
    }

    // Gibt zurueck, ob der Abgleich wirklich lief. `false` heisst "gerade beschaeftigt" -- der
    // Takt wartet dann kurz und versucht es noch einmal, statt das Intervall zu verschenken.
    @discardableResult
    func syncIfPossible(in modelContext: ModelContext) async -> Bool {
        guard backend.isConfigured else { return true }
        guard !isRunning else { return false }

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
        else { return true }

        // Vor allem anderen: gehoert der lokale Bestand ueberhaupt zu diesem Konto?
        AccountScope.adopt(userID: userID, in: modelContext)

        do {
            lastFailure = nil
            try await sync(userID: userID, in: modelContext)
        } catch {
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            ShoppingSyncLog.failure(error)
        }
        return true
    }

    // Nach dem Verlassen einer fremden Liste: der zuletzt geeinigte Stand muss mit weg. Sonst
    // liest der Planer beim naechsten Durchgang "hier weg, aber bekannt" als Loeschung und
    // schickt Grabsteine fuer eine Liste, die jemand anderem gehoert.
    func forgetSyncState(listID: UUID, itemIDs: [UUID]) async {
        guard let sessions = backend.sessions,
              let userID = try? await sessions.currentUserID()
        else { return }

        var state = ShoppingSyncState.load(for: userID)
        state.lists[listID] = nil
        for id in itemIDs {
            state.items[id] = nil
            state.images[id] = nil
        }
        state.save(for: userID)
    }

    // Hochgeladen wird sofort, wenn sich hier etwas aendert -- der Takt fragt nur noch nach, was
    // von anderswo kam. Verglichen wird dafuer allein hier gegen zuletzt geeinigt, ohne den
    // Server zu fragen: sonst haenge der Artikel auf der Liste wieder an einer Antwort aus dem
    // Netz, und genau das soll er nie.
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

        var state = ShoppingSyncState.load(for: userID)
        tally = (0, 0)

        if let mark = pushMarks.pending(ShoppingList.self) {
            let failures = failureCount
            let lists = keyed(ShoppingList.self, \.id, in: modelContext)
            await pushPending(local: lists.mapValues(Self.fingerprint(of:)), state: &state.lists, kind: .lists) { ids in
                try await self.backend.shopping.upsert(lists: ids.compactMap { lists[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(ShoppingList.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(ShoppingListItem.self) {
            let failures = failureCount
            // Ein Artikel ohne seine Liste hat auf dem Server nirgends hin.
            let items = keyed(ShoppingListItem.self, \.id, in: modelContext).filter { $0.value.list != nil }
            await pushPending(local: items.mapValues(Self.fingerprint(of:)), state: &state.items, kind: .items) { ids in
                let payloads = ids.compactMap { items[$0] }.compactMap { item in
                    (item.list?.id).map { Self.payload(of: item, listID: $0, userID: userID) }
                }
                try await self.backend.shopping.upsert(items: payloads)
            }
            pushMarks.settle(ShoppingListItem.self, mark, succeeded: failureCount == failures)
        }

        state.save(for: userID)

        if tally.pushed + tally.removed > 0 {
            print("[YuTrack] Einkauf hochgeladen: \(tally.pushed) geaendert, \(tally.removed) geloescht")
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
        kind: ShoppingRecordKind,
        upload: ([UUID]) async throws -> Void
    ) async {
        let pending = local.filter { state[$0.key] != $0.value }
        let vanished = state.keys.filter { local[$0] == nil }

        // Dieselbe Bremse wie im vollen Abgleich: ist hier alles weg und war es eben noch viel,
        // ist eher der lokale Bestand abhandengekommen, als dass jemand alles geloescht haette.
        guard !(local.isEmpty && vanished.count > 2) else {
            print("[YuTrack] Einkauf hochladen angehalten: haette alles geloescht")
            return
        }

        if !pending.isEmpty {
            do {
                try await upload(Array(pending.keys))
                for (id, fingerprint) in pending { state[id] = fingerprint }
                tally.pushed += pending.count
            } catch {
                lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
                ShoppingSyncLog.failure(error)
            }
        }

        guard !vanished.isEmpty else { return }
        do {
            try await backend.shopping.markDeleted(vanished, of: kind)
            for id in vanished { state[id] = nil }
            tally.removed += vanished.count
        } catch {
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            ShoppingSyncLog.failure(error)
        }
    }

    private func sync(userID: UUID, in modelContext: ModelContext) async throws {
        var state = ShoppingSyncState.load(for: userID)

        let localLists = (try? modelContext.fetch(FetchDescriptor<ShoppingList>())) ?? []
        let listsByID = Dictionary(localLists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let remoteLists = try await backend.shopping.lists(changedSince: nil)
        let remoteListsByID = Dictionary(remoteLists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let listPlan = ShoppingSyncPlanner.plan(
            local: listsByID.mapValues(Self.fingerprint(of:)),
            known: state.lists,
            remote: remoteListsByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remoteLists.filter(\.isDeleted).map(\.id))
        )

        guard !ShoppingSyncPlanner.looksLikeDataLoss(listPlan, localCount: listsByID.count, remoteCount: remoteListsByID.count) else {
            lastFailure = String(localized: "Der Abgleich haette alle Listen auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Einkauf angehalten: haette alle Listen geloescht")
            return
        }

        try await applyListPlan(listPlan, lists: listsByID, remote: remoteListsByID, userID: userID, state: &state, in: modelContext)

        // Erst nach den Listen, und nur fuer die, die es danach noch gibt: ein Artikel ohne seine
        // Liste hat nirgends hin.
        let survivingLists = (try? modelContext.fetch(FetchDescriptor<ShoppingList>())) ?? []
        let survivingByID = Dictionary(survivingLists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        try await syncItems(lists: survivingByID, userID: userID, state: &state, in: modelContext)

        await syncImages(lists: survivingByID, state: &state, in: modelContext)
        await refreshDirectory(userID: userID, listIDs: Array(survivingByID.keys), in: modelContext)

        state.save(for: userID)
        let applied = modelContext.hasChanges
        // Blieb das Speichern aus, darf sich kein Durchgang als erledigt merken.
        if !persist(modelContext) {
            passMarks = SyncPassMarks()
        }
        if applied {
            UnreadIndicators.shared.refreshShopping(in: modelContext)
        }

        // Nach dem Speichern: zwei Objekte mit derselben Kennung sind fuer die Oberflaeche
        // derselbe Eintrag -- sie stehen doppelt da, und eine Wischgeste faerbt beide Zeilen rot.
        // Aufgeraeumt wurde das bisher nur beim Start und beim Wechsel nach vorn; entsteht ein
        // Doppel waehrend der Abgleich laeuft, blieb es bis zum naechsten Start stehen.
        ShoppingDataMigrations.deduplicateShoppingListsAndItems(in: modelContext)
    }

    // Nicht `try?`: schlaegt das Speichern fehl, bleiben die gerade angelegten Artikel als
    // unbestaetigte Einfuegungen liegen -- der naechste Durchgang findet sie nicht und legt sie
    // ein zweites Mal an. Genau so entstehen Doppel, die ein Neustart wieder wegnimmt. Verschluckt
    // sieht das aus wie ein gelungener Abgleich.
    @discardableResult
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
            print("[YuTrack] Abgleich Einkauf: Speichern fehlgeschlagen -- \(error)")
            return false
        }
    }

    // Bilder laufen neben dem Fingerabdruck-Vergleich, nicht darin: ein neu aufgenommenes Foto
    // aendert weder Name noch Menge, der Eintrag gilt also als unveraendert und wuerde nie
    // hochgeladen. Verglichen werden dieselben drei Staende wie sonst auch -- hier, dort, und der
    // zuletzt geeinigte. Ohne den mittleren waere "hier kein Bild" nicht von "hier geloescht" zu
    // unterscheiden, und ein entferntes Bild kaeme beim naechsten Abgleich zurueck.
    private func syncImages(
        lists: [UUID: ShoppingList],
        state: inout ShoppingSyncState,
        in modelContext: ModelContext
    ) async {
        guard !lists.isEmpty else { return }

        let items = ((try? modelContext.fetch(FetchDescriptor<ShoppingListItem>())) ?? [])
            .filter { $0.list.map { lists[$0.id] != nil } ?? false }

        for item in items {
            guard let listID = item.list?.id else { continue }
            let known = state.images[item.id]

            // Der Abdruck kommt aus dem Zwischenspeicher; das Bild selbst wird erst gelesen, wenn
            // es wirklich hinausgeht. Sonst laege jedes Bild bei jedem Takt einmal im Speicher.
            if let digest = imageDigests.digest(of: item, data: { item.imageData }) {
                // Dort geloescht: wir waren uns ueber dieses Bild einig, und der Server kennt es
                // nicht mehr. Ein eigener, noch nicht gesendeter Stand sieht anders aus -- dann
                // steht kein geeinigter Abdruck dahinter.
                if digest == known, item.remoteImagePath == nil {
                    item.imageData = nil
                    item.imageThumbnailData = nil
                    imageDigests.remember(item, digest: nil)
                    state.images[item.id] = nil
                    continue
                }

                guard digest != known, let data = item.imageData else { continue }

                do {
                    let path = try await backend.images.upload(data, listID: listID, itemID: item.id)
                    item.remoteImagePath = path
                    try await backend.shopping.upsert(items: [Self.payload(of: item, listID: listID, userID: creator(of: item))])
                    state.images[item.id] = digest
                } catch {
                    ShoppingSyncLog.failure(error)
                }
                continue
            }

            if known != nil {
                // Hier war ein Bild und ist es nicht mehr: der Nutzer hat es entfernt.
                do {
                    // Nur wenn der Nutzer das Bild selbst entfernt hat -- beim Loeschen eines
                    // Artikels bleibt die Datei liegen. Eine geloeschte Datei ist endgueltig weg,
                    // eine Zeile laesst sich zurueckholen.
                    if let path = item.remoteImagePath {
                        try await backend.images.delete(path: path)
                    }
                    item.remoteImagePath = nil
                    try await backend.shopping.upsert(items: [Self.payload(of: item, listID: listID, userID: creator(of: item))])
                    state.images[item.id] = nil
                } catch {
                    ShoppingSyncLog.failure(error)
                }
                continue
            }

            if let path = item.remoteImagePath {
                do {
                    let data = try await backend.images.download(path: path)
                    // Das Bild kommt so herunter, wie es hochgeladen wurde -- die Vorschau wird
                    // daraus neu gerechnet, statt sie ein zweites Mal zu uebertragen.
                    let stored = ShoppingItemImage.prepare(data).map { prepared -> Data in
                        item.imageThumbnailData = prepared.thumbnail
                        return prepared.full
                    } ?? data
                    item.imageData = stored
                    let digest = ShoppingSyncFingerprint.image(stored)
                    imageDigests.remember(item, digest: digest)
                    state.images[item.id] = digest
                } catch {
                    ShoppingSyncLog.failure(error)
                }
            }
        }

        persist(modelContext)
    }

    private func creator(of item: ShoppingListItem) -> UUID? {
        item.addedByUserRecordName.flatMap(UUID.init(uuidString:))
    }

    // Zwei zusaetzliche Abfragen je Abgleich, dafuer traegt jede Zeile den Namen dessen, der sie
    // angelegt hat. Faellt eine davon aus, bleibt das Verzeichnis wie es war -- ein fehlender
    // Avatar ist besser als eine Liste, die deshalb nicht abgleicht.
    private func refreshDirectory(userID: UUID, listIDs: [UUID], in modelContext: ModelContext) async {
        guard !listIDs.isEmpty else { return }

        do {
            let members = try await backend.shopping.members(ofLists: listIDs)
            // Das eigene Profil gehoert dazu: sonst steht an den eigenen Zeilen "Du" statt der
            // Initialen, und der Avatar sieht anders aus als der, den die anderen sehen.
            let profiles = try await backend.shopping.profiles(ids: Array(Set(members.map(\.userID))))
            let photos = await profilePhotos(for: profiles, userID: userID, in: modelContext)
            ShoppingMemberDirectory.shared.update(
                currentUserID: userID,
                members: members,
                profiles: profiles,
                photos: photos
            )
            await SeatStatusRefresher.shared.refresh(using: backend)
        } catch {
            ShoppingSyncLog.failure(error)
        }
    }

    // Das eigene Bild geht hoch, die fremden kommen herunter. Gehalten wird beides nur im
    // Verzeichnis: die Bilder der anderen sind eine Anzeige, kein Bestand -- sie gehoeren nicht
    // in den eigenen Speicher.
    private func profilePhotos(
        for profiles: [RemoteProfile],
        userID: UUID,
        in modelContext: ModelContext
    ) async -> [UUID: Data] {
        var descriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        descriptor.fetchLimit = 1
        let settings = (try? modelContext.fetch(descriptor))?.first

        // Dieselben drei Staende wie bei den Artikelbildern -- hier, dort, und der zuletzt
        // geeinigte (`shareAvatarPhotoFingerprint`). Ohne den mittleren ist "hier kein Bild" nicht
        // von "hier geloescht" zu unterscheiden: das eine soll das Bild vom Server holen, das
        // andere es dort entfernen.
        let ownProfile = profiles.first { $0.userID == userID }

        if let own = settings?.shareAvatarPhotoData {
            let digest = ShoppingSyncFingerprint.image(own)
            if settings?.shareAvatarPhotoFingerprint != digest {
                do {
                    let path = try await backend.images.uploadProfilePhoto(own, userID: userID)
                    var profile = ownProfile
                        ?? RemoteProfile(userID: userID, displayName: nil, avatarColorSlot: nil, avatarPath: nil)
                    profile.avatarPath = path
                    profile.avatarColorSlot = settings?.shareAvatarColorSlot
                    try await backend.shopping.upsertOwnProfile(profile)
                    settings?.shareAvatarPhotoFingerprint = digest
                    persist(modelContext)
                } catch {
                    ShoppingSyncLog.failure(error)
                }
            }
        } else if settings?.shareAvatarPhotoFingerprint != nil {
            // Hier entfernt: der Server muss es erfahren. Sonst sieht man selbst kein Bild mehr,
            // die anderen aber weiterhin das alte.
            do {
                if let path = ownProfile?.avatarPath {
                    try await backend.images.deleteProfilePhoto(path: path)
                }
                var profile = ownProfile
                    ?? RemoteProfile(userID: userID, displayName: nil, avatarColorSlot: nil, avatarPath: nil)
                profile.avatarPath = nil
                try await backend.shopping.upsertOwnProfile(profile)
                settings?.shareAvatarPhotoFingerprint = nil
                persist(modelContext)
            } catch {
                ShoppingSyncLog.failure(error)
            }
        } else if let path = ownProfile?.avatarPath {
            // Von dort geholt: das Bild gehoert zur Person und steht laengst im Profil -- ohne
            // diesen Weg sieht man es auf einem neuen Geraet ueberall, nur bei sich selbst nicht.
            if let data = try? await backend.images.downloadProfilePhoto(path: path) {
                settings?.shareAvatarPhotoData = data
                settings?.shareAvatarPhotoFingerprint = ShoppingSyncFingerprint.image(data)
                persist(modelContext)
            }
        }

        // Das eigene Bild liegt in den Einstellungen und nicht im Verzeichnis -- ohne diese Zeile
        // sieht man in der Mitgliederliste ueberall ein Gesicht, nur bei sich selbst nicht.
        var photos: [UUID: Data] = [:]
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

    private func applyListPlan(
        _ plan: ShoppingSyncPlanner.Plan,
        lists: [UUID: ShoppingList],
        remote: [UUID: RemoteShoppingList],
        userID: UUID,
        state: inout ShoppingSyncState,
        in modelContext: ModelContext
    ) async throws {
        for id in plan.apply {
            guard let payload = remote[id] else { continue }
            let list = lists[id] ?? {
                let created = ShoppingList(name: payload.name)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            list.name = payload.name
            list.emoji = payload.emoji ?? ""
            list.financeGroupID = payload.financeGroupID
            Self.adoptLayout(from: payload, for: list, in: modelContext)
            state.lists[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let list = lists[id] else { continue }
            modelContext.delete(list)
            state.lists[id] = nil
        }

        let pushed = plan.push.compactMap { id -> RemoteShoppingList? in
            guard let list = lists[id] else { return nil }
            return Self.payload(of: list, ownerID: userID)
        }
        // Einzeln statt in einem Rutsch: gehoert **eine** Liste einem anderen Konto, weist der
        // Server sie ab -- und mit ihr den ganzen Stapel, also auch die gerade erst angelegte.
        // Genau daran scheiterte das Einladen zu einer frischen Liste.
        for payload in pushed {
            do {
                try await backend.shopping.upsert(lists: [payload])
                state.lists[payload.id] = Self.fingerprint(of: payload)
            } catch let error as BackendError {
                if case .forbidden = error {
                    lastFailure = String(
                        format: String(localized: "„%@“ gehört auf dem Server einem anderen Konto und wird nicht abgeglichen."),
                        payload.name
                    )
                } else {
                    lastFailure = error.errorDescription
                }
                ShoppingSyncLog.failure(error)
            }
        }

        // Geloescht wird auf dem Server als Grabstein, nicht als entfernte Zeile: ein anderes
        // Geraet erfaehrt sonst nie davon und legt den Eintrag beim naechsten Senden wieder an.
        let tombstones = plan.deleteOnServer.compactMap { id -> RemoteShoppingList? in
            guard var payload = remote[id] else { return nil }
            payload.deletedAt = Date()
            return payload
        }
        if !tombstones.isEmpty {
            try await backend.shopping.upsert(lists: tombstones)
            for payload in tombstones { state.lists[payload.id] = nil }
        }
    }

    private func syncItems(
        lists: [UUID: ShoppingList],
        userID: UUID,
        state: inout ShoppingSyncState,
        in modelContext: ModelContext
    ) async throws {
        guard !lists.isEmpty else { return }

        let remoteItems = try await backend.shopping.items(inLists: Array(lists.keys), changedSince: nil)
        // Der Stand der Listen gehoert mit hinein: welche Artikel der Server nennt, haengt daran,
        // welche Listen es gerade gibt.
        let signature = RemoteSignature.of(remoteItems) &+ UInt64(lists.count)
        guard let mark = passMarks.pending(ShoppingListItem.self, remote: signature) else { return }
        let failures = failureCount

        let allItems = (try? modelContext.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
        // Was unter "Zuletzt gelöscht" liegt, gilt fuer den Abgleich als weg: es bekommt auf dem
        // Server den Grabstein und kommt erst zurueck, wenn es hier zurueckgeholt wird.
        let itemsInScope = allItems.filter { $0.list.map { lists[$0.id] != nil } ?? false }
        let localItems = itemsInScope.filter { $0.deletedAt == nil }
        let itemsByID = Dictionary(localItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Nachgeschlagen wird ueber **alle** Artikel, nicht nur ueber die der abgeglichenen
        // Listen. Der Plan darf eingeschraenkt sein -- er soll nur diese Listen betreffen --,
        // das Nachschlagen davor nicht: sonst entsteht fuer einen Artikel, der gerade an keiner
        // davon haengt, ein **zweiter** mit derselben Kennung. Zwei Objekte mit gleicher `id`
        // sind fuer die Oberflaeche derselbe Eintrag: sie stehen doppelt da, und eine Wischgeste
        // faerbt beide Zeilen rot. Bemerkt wurde es erst beim naechsten Start, weil
        // `deduplicateShoppingListsAndItems` dort aufraeumt.
        var knownByID = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let remoteByID = Dictionary(remoteItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let plan = ShoppingSyncPlanner.plan(
            local: itemsByID.mapValues(Self.fingerprint(of:)),
            known: state.items,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remoteItems.filter(\.isDeleted).map(\.id))
        )

        // Die Bremse zaehlt **mit** "Zuletzt gelöscht": nach einem Einkauf, bei dem alles abgehakt
        // wurde, zaehlt kein Artikel mehr als vorhanden, liegt aber noch da -- das ist kein
        // verlorener Bestand, sondern genau die Loeschung, die zum Server soll. Verloren waere er
        // erst, wenn auch die zuletzt geloeschten fehlen.
        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: itemsInScope.count, remoteCount: remoteByID.count) else {
            print("[YuTrack] Abgleich Einkauf angehalten: haette alle Artikel geloescht")
            return
        }

        for id in plan.apply {
            guard let payload = remoteByID[id], let list = lists[payload.listID] else { continue }
            let item: ShoppingListItem
            if let existing = knownByID[id] {
                item = existing
            } else {
                let created = ShoppingListItem(name: payload.name, categoryName: payload.categoryName)
                created.id = payload.id
                created.list = list
                // Wann der Artikel entstanden ist, sagt der Server -- nicht wann er hier ankam.
                // Sonst gilt beim ersten Empfangen einer Liste jeder Artikel als eben erst
                // hinzugefuegt.
                created.createdAt = payload.createdAt
                modelContext.insert(created)
                // Sofort vermerken: `plan.apply` ist eine Liste, keine Menge, und ein zweites Mal
                // dieselbe Kennung darf kein zweites Objekt ergeben.
                knownByID[id] = created
                item = created
            }
            item.name = payload.name
            item.quantity = payload.quantity
            item.unit = ShoppingUnit.canonical(payload.unit ?? ShoppingUnit.defaultUnit)
            item.categoryName = payload.categoryName
            item.isCompleted = payload.isCompleted
            item.deletedAt = nil
            // Wer den Artikel angelegt hat, kommt vom Server und wird nie ueberschrieben -- die
            // Spalte aendert sich beim Bearbeiten ohnehin nicht.
            if item.addedByUserRecordName == nil {
                item.addedByUserRecordName = payload.createdByUserID?.uuidString
            }
            if let path = payload.imagePath, item.remoteImagePath != path {
                item.remoteImagePath = path
            }
            state.items[id] = Self.fingerprint(of: payload)
        }

        // Nicht entfernt, sondern nach "Zuletzt gelöscht": was jemand anderes vom Zettel nimmt,
        // laesst sich hier genauso zurueckholen wie das Eigene.
        for id in plan.deleteLocally {
            guard let item = itemsByID[id] else { continue }
            ShoppingRecentlyDeleted.moveToTrash(item)
            state.items[id] = nil
        }

        // Bildpfad und Ersteller stehen bewusst nicht im Fingerabdruck -- ein nachtraeglich
        // hinzugefuegtes Foto aendert weder Name noch Menge. Damit gilt der Artikel als
        // unveraendert, es gaebe kein Anwenden, und das andere Geraet erfuehre den Pfad nie.
        // Deshalb werden diese beiden Felder unabhaengig vom Plan nachgezogen.
        for (id, payload) in remoteByID where !payload.isDeleted {
            guard let item = knownByID[id] else { continue }
            if item.remoteImagePath != payload.imagePath {
                item.remoteImagePath = payload.imagePath
            }
            if item.addedByUserRecordName == nil, let creator = payload.createdByUserID {
                item.addedByUserRecordName = creator.uuidString
            }
        }

        let pushed = plan.push.compactMap { id -> RemoteShoppingItem? in
            guard let item = itemsByID[id], let listID = item.list?.id else { return nil }
            return Self.payload(of: item, listID: listID, userID: userID)
        }
        // Artikel gehen in Haeppchen hoch: ein abgewiesener Artikel -- etwa in einer Liste, die
        // inzwischen jemand anderem gehoert -- darf die uebrigen nicht mitreissen.
        for chunk in stride(from: 0, to: pushed.count, by: 50).map({ Array(pushed[$0..<min($0 + 50, pushed.count)]) }) {
            do {
                try await backend.shopping.upsert(items: chunk)
                for payload in chunk { state.items[payload.id] = Self.fingerprint(of: payload) }
            } catch {
                lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
                ShoppingSyncLog.failure(error)
            }
        }

        let tombstones = plan.deleteOnServer.compactMap { id -> RemoteShoppingItem? in
            guard var payload = remoteByID[id] else { return nil }
            payload.deletedAt = Date()
            return payload
        }
        if !tombstones.isEmpty {
            try await backend.shopping.upsert(items: tombstones)
            for payload in tombstones { state.items[payload.id] = nil }
        }

        passMarks.settle(ShoppingListItem.self, mark, succeeded: failureCount == failures)
    }

    // Das Layout des Eigentuemers reist als Namensliste mit -- dieselbe Loesung wie beim
    // CloudKit-Abgleich. Ohne sie ordnet der Gast jeden Artikel gegen seine eigenen Kategorien ein,
    // und was er nicht kennt, landet in "Sonstiges". Ein eigenes Layout des Gastes bleibt
    // unangetastet: hat er sich einmal fuer eines entschieden, gilt seine Wahl.
    private static func adoptLayout(
        from payload: RemoteShoppingList,
        for list: ShoppingList,
        in modelContext: ModelContext
    ) {
        guard !payload.categoryNames.isEmpty, !list.hasCustomLayoutChoice else { return }

        let layoutName = payload.layoutName ?? payload.name
        let layout = list.layout ?? {
            let created = ShoppingLayout(name: layoutName)
            created.sharedFromListID = payload.id
            modelContext.insert(created)
            list.layout = created
            return created
        }()

        guard layout.sharedFromListID == payload.id else { return }

        layout.name = layoutName
        let existing = layout.categories
        let existingByName = Dictionary(existing.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, name) in payload.categoryNames.enumerated() {
            if let category = existingByName[name] {
                category.sortOrder = index
            } else {
                modelContext.insert(ShoppingCategory(name: name, sortOrder: index, layout: layout))
            }
        }

        for category in existing where !payload.categoryNames.contains(category.name) {
            modelContext.delete(category)
        }
    }

    private static func fingerprint(of list: ShoppingList) -> String {
        ShoppingSyncFingerprint.list(
            name: list.name,
            emoji: list.emoji,
            layoutName: list.layout?.name,
            categoryNames: (list.layout?.categories ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.name),
            financeGroupID: list.financeGroupID
        )
    }

    private static func fingerprint(of payload: RemoteShoppingList) -> String {
        ShoppingSyncFingerprint.list(
            name: payload.name,
            emoji: payload.emoji,
            layoutName: payload.layoutName,
            categoryNames: payload.categoryNames,
            financeGroupID: payload.financeGroupID
        )
    }

    private static func fingerprint(of item: ShoppingListItem) -> String {
        ShoppingSyncFingerprint.item(
            name: item.name,
            quantity: item.quantity,
            unit: item.unit,
            categoryName: item.categoryName,
            isCompleted: item.isCompleted,
            sortOrder: 0
        )
    }

    private static func fingerprint(of payload: RemoteShoppingItem) -> String {
        ShoppingSyncFingerprint.item(
            name: payload.name,
            quantity: payload.quantity,
            unit: payload.unit,
            categoryName: payload.categoryName,
            isCompleted: payload.isCompleted,
            sortOrder: payload.sortOrder
        )
    }

    private static func payload(of list: ShoppingList, ownerID: UUID) -> RemoteShoppingList {
        RemoteShoppingList(
            id: list.id,
            ownerID: ownerID,
            name: list.name,
            emoji: list.emoji,
            layoutName: list.layout?.name,
            categoryNames: (list.layout?.categories ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.name),
            financeGroupID: list.financeGroupID,
            updatedAt: Date(),
            deletedAt: nil
        )
    }

    private static func payload(of item: ShoppingListItem, listID: UUID, userID: UUID?) -> RemoteShoppingItem {
        RemoteShoppingItem(
            id: item.id,
            listID: listID,
            name: item.name,
            quantity: item.quantity,
            unit: item.unit,
            categoryName: item.categoryName,
            isCompleted: item.isCompleted,
            sortOrder: 0,
            // Wer den Artikel angelegt hat, aendert sich nicht dadurch, dass jemand anderes ihn
            // sendet -- der Uebergebene ist nur der Rueckfall fuer den ersten Versand.
            createdByUserID: item.addedByUserRecordName.flatMap(UUID.init(uuidString:)) ?? userID,
            imagePath: item.remoteImagePath,
            createdAt: item.createdAt,
            updatedAt: Date(),
            deletedAt: nil
        )
    }
}

nonisolated enum ShoppingSyncLog {
    static func failure(_ error: Error) {
        // Bewusst nur ins Log: ein fehlgeschlagener Abgleich darf den Einkauf nicht unterbrechen.
        // Die Daten stehen lokal, der naechste Versuch kommt beim naechsten Start.
        print("[YuTrack] Abgleich Einkauf: \(error.localizedDescription)")
    }
}
