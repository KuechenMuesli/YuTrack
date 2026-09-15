import CryptoKit
import Foundation
import SwiftData

// Derselbe Dreiervergleich wie beim Einkauf und bei den Finanzen -- hier, dort, zuletzt geeinigt.
// Geschrieben wird weiterhin sofort lokal, der Abgleich laeuft danach.
@MainActor
final class NutritionSyncEngine {
    static let shared = NutritionSyncEngine()

    private let backend: BackendEnvironment
    private var isRunning = false

    private(set) var lastFailure: String? {
        didSet { if lastFailure != nil { failureCount += 1 } }
    }
    private var failureCount = 0

    private var tally = (pushed: 0, applied: 0, removed: 0)
    // Getrennt fuer Takt und Hochladen: der Takt merkt sich dazu den Stand des Servers, das
    // Hochladen nur, was hier seit dem letzten Mal gespeichert wurde.
    private var passMarks = SyncPassMarks()
    private var pushMarks = SyncPassMarks()
    // Der gehaltene Stand des Servers je Art, siehe `RemoteReplica`.
    private let remoteFoodLogs = RemoteReplica<RemoteFoodLog>()
    private let remoteWeightLogs = RemoteReplica<RemoteWeightLog>()
    private let remoteDayStatuses = RemoteReplica<RemoteFoodLogDayStatus>()
    private let remoteCalorieTargets = RemoteReplica<RemoteDailyCalorieTarget>()
    private let remoteRecipes = RemoteReplica<RemoteCustomFoodRecipe>()
    private let remoteIconRules = RemoteReplica<RemoteFoodIconRule>()
    private let remoteServingRules = RemoteReplica<RemoteFoodServingRule>()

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

        var state = NutritionSyncState.load(for: userID)
        lastFailure = nil
        tally = (0, 0, 0)

        await syncFoodLogs(userID: userID, state: &state, in: modelContext)
        await syncWeightLogs(userID: userID, state: &state, in: modelContext)
        await syncDayStatuses(userID: userID, state: &state, in: modelContext)
        await syncCalorieTargets(userID: userID, state: &state, in: modelContext)
        await syncRecipes(userID: userID, state: &state, in: modelContext)
        await syncIconRules(userID: userID, state: &state, in: modelContext)
        await syncServingRules(userID: userID, state: &state, in: modelContext)
        await syncNutritionProfile(userID: userID, state: &state, in: modelContext)

        // Blieb das Speichern aus, ist der geeinigte Stand nicht geschrieben -- dann darf sich
        // auch kein Durchgang als erledigt merken.
        guard persist(modelContext) else {
            passMarks = SyncPassMarks()
            return
        }
        state.save(for: userID)

        // Ein stummer Abgleich sieht aus wie ein gelungener. Nur melden, wenn sich etwas bewegt
        // hat -- alle acht Sekunden eine Zeile "nichts zu tun" waere Rauschen.
        if tally != (0, 0, 0) {
            print("[YuTrack] Abgleich Kalorien: \(tally.pushed) hoch, \(tally.applied) herunter, \(tally.removed) entfernt")
        }
    }

    // Hochgeladen wird sofort, wenn sich hier etwas aendert -- der Takt fragt nur nach, was von
    // anderswo kam. Verglichen wird dafuer allein hier gegen zuletzt geeinigt: haette das
    // Hochladen erst eine Antwort des Servers abzuwarten, haenge das Speichern wieder am Netz.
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

        var state = NutritionSyncState.load(for: userID)
        tally = (0, 0, 0)

        if let mark = pushMarks.pending(FoodLog.self) {
            let failures = failureCount
            let logs = fetched(FoodLog.self, \.id, in: modelContext)
            await pushPending(local: logs.mapValues(Self.fingerprint(of:)), state: &state.foodLogs, kind: .foodLogs) { ids in
                try await self.backend.nutrition.upsert(foodLogs: ids.compactMap { logs[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FoodLog.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(WeightLog.self) {
            let failures = failureCount
            let weights = syncableWeightLogs(in: modelContext)
            await pushPending(local: weights.mapValues(Self.fingerprint(of:)), state: &state.weightLogs, kind: .weightLogs) { ids in
                try await self.backend.nutrition.upsert(weightLogs: ids.compactMap { weights[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(WeightLog.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FoodLogDayStatus.self) {
            let failures = failureCount
            let statuses = fetched(FoodLogDayStatus.self, \.id, in: modelContext)
            await pushPending(local: statuses.mapValues(Self.fingerprint(of:)), state: &state.dayStatuses, kind: .dayStatuses) { ids in
                try await self.backend.nutrition.upsert(dayStatuses: ids.compactMap { statuses[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FoodLogDayStatus.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(DailyCalorieTargetLog.self) {
            let failures = failureCount
            let targets = fetched(DailyCalorieTargetLog.self, \.id, in: modelContext)
            await pushPending(local: targets.mapValues(Self.fingerprint(of:)), state: &state.calorieTargets, kind: .calorieTargets) { ids in
                try await self.backend.nutrition.upsert(calorieTargets: ids.compactMap { targets[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(DailyCalorieTargetLog.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(CustomFoodRecipe.self) {
            let failures = failureCount
            let recipes = fetched(CustomFoodRecipe.self, \.id, in: modelContext)
            await pushPending(local: recipes.mapValues(Self.fingerprint(of:)), state: &state.recipes, kind: .recipes) { ids in
                try await self.backend.nutrition.upsert(recipes: ids.compactMap { recipes[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(CustomFoodRecipe.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FoodIconRule.self) {
            let failures = failureCount
            let iconRules = fetched(FoodIconRule.self, \.id, in: modelContext)
            await pushPending(local: iconRules.mapValues(Self.fingerprint(of:)), state: &state.iconRules, kind: .iconRules) { ids in
                try await self.backend.nutrition.upsert(iconRules: ids.compactMap { iconRules[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FoodIconRule.self, mark, succeeded: failureCount == failures)
        }

        if let mark = pushMarks.pending(FoodServingRule.self) {
            let failures = failureCount
            let servingRules = fetched(FoodServingRule.self, \.id, in: modelContext)
            await pushPending(local: servingRules.mapValues(Self.fingerprint(of:)), state: &state.servingRules, kind: .servingRules) { ids in
                try await self.backend.nutrition.upsert(servingRules: ids.compactMap { servingRules[$0] }.map { Self.payload(of: $0, ownerID: userID) })
            }
            pushMarks.settle(FoodServingRule.self, mark, succeeded: failureCount == failures)
        }

        state.save(for: userID)

        if tally.pushed + tally.removed > 0 {
            print("[YuTrack] Kalorien hochgeladen: \(tally.pushed) geaendert, \(tally.removed) geloescht")
        }
    }

    private func pushPending(
        local: [UUID: String],
        state: inout [UUID: String],
        kind: NutritionRecordKind,
        upload: ([UUID]) async throws -> Void
    ) async {
        let pending = local.filter { state[$0.key] != $0.value }
        let vanished = state.keys.filter { local[$0] == nil }

        // Dieselbe Bremse wie im vollen Abgleich: ist hier alles weg und war es eben noch viel,
        // ist eher der lokale Bestand abhandengekommen, als dass jemand alles geloescht haette.
        guard !(local.isEmpty && vanished.count > 2) else {
            print("[YuTrack] Kalorien hochladen angehalten: haette alles geloescht")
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
            try await backend.nutrition.markDeleted(vanished, of: kind)
            for id in vanished { state[id] = nil }
            tally.removed += vanished.count
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
        lastFailure = reason
        print("[YuTrack] Kalorien hochladen: \(reason)")
    }

    private func syncFoodLogs(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteFoodLogs.rows(
                probe: { try await self.backend.nutrition.stamps(of: .foodLogs, since: $0) },
                fetch: { try await self.backend.nutrition.foodLogs(changedSince: nil) }
            )
        }, "Mahlzeiten") else { return }
        guard let mark = passMarks.pending(FoodLog.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FoodLog.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Mahlzeiten)") {
            let byID = fetched(FoodLog.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.foodLogs,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let log = byID[id] ?? {
                let created = FoodLog(name: payload.name, calories: payload.calories, date: payload.date)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            log.name = payload.name
            log.calories = payload.calories
            log.date = payload.date
            log.barcode = payload.barcode
            log.servingDescription = payload.servingDescription
            log.proteinGrams = payload.proteinGrams
            log.fatGrams = payload.fatGrams
            log.carbohydrateGrams = payload.carbohydrateGrams
            log.icon = payload.icon
            state.foodLogs[id] = Self.fingerprint(of: payload)
        }

        // Was ein anderes Geraet geloescht hat, landet auch hier unter "Zuletzt gelöscht".
        for id in plan.deleteLocally {
            guard let log = byID[id] else { continue }
            NutritionTrash.moveToTrash(log, in: modelContext)
            state.foodLogs[id] = nil
        }

        for id in plan.push {
            guard let log = byID[id] else { continue }
            let payload = Self.payload(of: log, ownerID: userID)
            await push(state: &state.foodLogs, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(foodLogs: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.foodLogs, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(foodLogs: [payload])
            }
        }
    }

    // Gewichte aus Apple Health bleiben auf dem Geraet. HealthKit-Daten duerfen nicht auf fremde
    // Server (App-Review-Richtlinie 5.1.3), und noetig ist es auch nicht: jedes Geraet liest sie
    // selbst aus Health. Nur selbst erfasste Gewichte reisen mit. Ein Health-Gewicht, das frueher
    // schon hochgeladen wurde, fehlt jetzt im lokalen Bestand des Planers und bekommt so den
    // Grabstein -- der Server raeumt sich damit von selbst auf.
    private func syncableWeightLogs(in modelContext: ModelContext) -> [UUID: WeightLog] {
        fetched(WeightLog.self, \.id, in: modelContext).filter { $0.value.source != HealthDataSync.source }
    }

    private func syncWeightLogs(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteWeightLogs.rows(
                probe: { try await self.backend.nutrition.stamps(of: .weightLogs, since: $0) },
                fetch: { try await self.backend.nutrition.weightLogs(changedSince: nil) }
            )
        }, "Gewicht") else { return }
        guard let mark = passMarks.pending(WeightLog.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(WeightLog.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Gewicht)") {
            let byID = syncableWeightLogs(in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.weightLogs,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            // Ein Health-Gewicht von frueher auf dem Server: nicht anlegen, es kommt aus Health
            // selbst -- und beim naechsten Durchgang bekommt es den Grabstein.
            if payload.source == HealthDataSync.source {
                state.weightLogs[id] = Self.fingerprint(of: payload)
                continue
            }
            let log = byID[id] ?? {
                let created = WeightLog(weightKilograms: payload.weightKilograms, date: payload.date, source: payload.source)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            log.weightKilograms = payload.weightKilograms
            log.date = payload.date
            log.source = payload.source
            state.weightLogs[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let log = byID[id] else { continue }
            modelContext.delete(log)
            state.weightLogs[id] = nil
        }

        for id in plan.push {
            guard let log = byID[id] else { continue }
            let payload = Self.payload(of: log, ownerID: userID)
            await push(state: &state.weightLogs, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(weightLogs: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.weightLogs, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(weightLogs: [payload])
            }
        }
    }

    private func syncDayStatuses(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteDayStatuses.rows(
                probe: { try await self.backend.nutrition.stamps(of: .dayStatuses, since: $0) },
                fetch: { try await self.backend.nutrition.dayStatuses(changedSince: nil) }
            )
        }, "Tagesstatus") else { return }
        guard let mark = passMarks.pending(FoodLogDayStatus.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FoodLogDayStatus.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Tagesstatus)") {
            let byID = fetched(FoodLogDayStatus.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.dayStatuses,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let status = byID[id] ?? {
                let created = FoodLogDayStatus(date: payload.date, isComplete: payload.isComplete)
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            status.date = payload.date
            status.isComplete = payload.isComplete
            state.dayStatuses[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let status = byID[id] else { continue }
            modelContext.delete(status)
            state.dayStatuses[id] = nil
        }

        for id in plan.push {
            guard let status = byID[id] else { continue }
            let payload = Self.payload(of: status, ownerID: userID)
            await push(state: &state.dayStatuses, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(dayStatuses: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.dayStatuses, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(dayStatuses: [payload])
            }
        }
    }

    private func syncCalorieTargets(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteCalorieTargets.rows(
                probe: { try await self.backend.nutrition.stamps(of: .calorieTargets, since: $0) },
                fetch: { try await self.backend.nutrition.calorieTargets(changedSince: nil) }
            )
        }, "Kalorienziele") else { return }
        guard let mark = passMarks.pending(DailyCalorieTargetLog.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(DailyCalorieTargetLog.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Kalorienziele)") {
            let byID = fetched(DailyCalorieTargetLog.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.calorieTargets,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let target = byID[id] ?? {
                let created = DailyCalorieTargetLog(date: payload.date, calories: payload.calories)
                created.id = payload.id
                created.createdAt = payload.createdAt
                modelContext.insert(created)
                return created
            }()
            target.dayKey = payload.dayKey
            target.date = payload.date
            target.calories = payload.calories
            state.calorieTargets[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let target = byID[id] else { continue }
            modelContext.delete(target)
            state.calorieTargets[id] = nil
        }

        for id in plan.push {
            guard let target = byID[id] else { continue }
            let payload = Self.payload(of: target, ownerID: userID)
            await push(state: &state.calorieTargets, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(calorieTargets: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.calorieTargets, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(calorieTargets: [payload])
            }
        }
    }

    private func syncRecipes(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteRecipes.rows(
                probe: { try await self.backend.nutrition.stamps(of: .recipes, since: $0) },
                fetch: { try await self.backend.nutrition.recipes(changedSince: nil) }
            )
        }, "Rezepte") else { return }
        guard let mark = passMarks.pending(CustomFoodRecipe.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(CustomFoodRecipe.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Rezepte)") {
            let byID = fetched(CustomFoodRecipe.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.recipes,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let recipe = byID[id] ?? {
                let created = CustomFoodRecipe(
                    name: payload.name, unitName: payload.unitName, calories: payload.calories,
                    createdAt: payload.createdAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            recipe.name = payload.name
            recipe.unitName = payload.unitName
            recipe.calories = payload.calories
            recipe.proteinGrams = payload.proteinGrams
            recipe.fatGrams = payload.fatGrams
            recipe.carbohydrateGrams = payload.carbohydrateGrams
            recipe.ingredientsJSON = payload.ingredientsJSON
            state.recipes[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let recipe = byID[id] else { continue }
            modelContext.delete(recipe)
            state.recipes[id] = nil
        }

        for id in plan.push {
            guard let recipe = byID[id] else { continue }
            let payload = Self.payload(of: recipe, ownerID: userID)
            await push(state: &state.recipes, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(recipes: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.recipes, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(recipes: [payload])
            }
        }
    }

    private func syncIconRules(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteIconRules.rows(
                probe: { try await self.backend.nutrition.stamps(of: .iconRules, since: $0) },
                fetch: { try await self.backend.nutrition.iconRules(changedSince: nil) }
            )
        }, "Symbolregeln") else { return }
        guard let mark = passMarks.pending(FoodIconRule.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FoodIconRule.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Symbolregeln)") {
            let byID = fetched(FoodIconRule.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.iconRules,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let rule = byID[id] ?? {
                let created = FoodIconRule(
                    key: payload.key, icon: payload.icon, productName: payload.productName,
                    barcode: payload.barcode, updatedAt: payload.learnedAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            rule.key = payload.key
            rule.icon = payload.icon
            rule.productName = payload.productName
            rule.barcode = payload.barcode
            rule.updatedAt = payload.learnedAt
            state.iconRules[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let rule = byID[id] else { continue }
            modelContext.delete(rule)
            state.iconRules[id] = nil
        }

        for id in plan.push {
            guard let rule = byID[id] else { continue }
            let payload = Self.payload(of: rule, ownerID: userID)
            await push(state: &state.iconRules, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(iconRules: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.iconRules, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(iconRules: [payload])
            }
        }
    }

    // Das Koerperprofil -- Zielgewicht, Groesse, Alter, Geschlecht, Aktivitaetsgrad.
    //
    // Es liegt in `UserSettings` und damit im iCloud-Speicher, nicht im Kalorien-Speicher. Ohne
    // diesen Abgleich hing es allein an iCloud: kam es auf einem Geraet nicht an, galt es dort als
    // unvollstaendig, und `NutritionTargetCalculator` lieferte seinen Rueckfallwert. Das Geraet
    // schrieb den dann als Tagesziel fort -- und weil **das** abgeglichen wird, ueberschrieb es
    // die richtige Zahl fuer alle.
    //
    // **Ein unvollstaendiges Profil wird nie hochgeladen, solange dort ein vollstaendiges steht.**
    // Genau das ist der Fall, der den Schaden angerichtet hat: das Geraet ohne Profil haette sein
    // leeres sonst ueber das gepflegte geschoben. Umgekehrt darf es sich das vorhandene holen.
    //
    // Ohne Grabsteine: es gibt je Konto genau eine Zeile, und sie wird nie geloescht. Der
    // Dreiervergleich bleibt trotzdem, siehe unten.
    private func syncNutritionProfile(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        var descriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        descriptor.fetchLimit = 1
        guard let settings = (try? modelContext.fetch(descriptor))?.first else { return }

        let local = RemoteNutritionProfile(
            ownerID: userID,
            targetWeightKilograms: settings.targetWeightKilograms,
            heightCentimeters: settings.heightCentimeters,
            ageYears: settings.ageYears,
            sex: settings.profileSex,
            activityFactor: settings.activityFactor,
            weeklyChangePercent: settings.weeklyWeightChangePercent,
            updatedAt: Date()
        )

        let remote: RemoteNutritionProfile?
        do {
            remote = try await backend.nutrition.nutritionProfile()
        } catch {
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            print("[YuTrack] Abgleich Kalorien (Koerperprofil): \(lastFailure ?? "")")
            return
        }

        // Derselbe Dreiervergleich wie bei allem hier -- hier, dort, zuletzt geeinigt --, nur ueber
        // genau einen Datensatz. Ohne den mittleren Stand gewaenne bei jedem Takt das Geraet, das
        // gerade tickt, und eine Aenderung vom anderen Geraet waere acht Sekunden spaeter weg.
        let decision = NutritionProfileSync.decide(
            local: local.fingerprint,
            localIsComplete: local.isComplete,
            remote: remote?.fingerprint,
            remoteIsComplete: remote?.isComplete ?? false,
            known: state.profile
        )

        switch decision {
        case .push:
            if await push(profile: local) {
                state.profile = local.fingerprint
            }
        case .apply:
            guard let remote else { return }
            apply(remote, to: settings)
            state.profile = remote.fingerprint
        case .nothing:
            if let remote, state.profile == nil, local.fingerprint == remote.fingerprint {
                state.profile = local.fingerprint
            }
        }
    }

    @discardableResult
    private func push(profile: RemoteNutritionProfile) async -> Bool {
        do {
            try await backend.nutrition.upsert(nutritionProfile: profile)
            return true
        } catch {
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            print("[YuTrack] Koerperprofil nicht hochgeladen: \(lastFailure ?? "")")
            return false
        }
    }

    // Nur schreiben, was anders ist: jede Zuweisung gilt als Aenderung, und eine Speicherung der
    // Einstellungen stoesst die iCloud-Spiegelung des alten Speichers an.
    private func apply(_ profile: RemoteNutritionProfile, to settings: UserSettings) {
        if settings.targetWeightKilograms != profile.targetWeightKilograms {
            settings.targetWeightKilograms = profile.targetWeightKilograms
        }
        if settings.heightCentimeters != profile.heightCentimeters {
            settings.heightCentimeters = profile.heightCentimeters
        }
        if settings.ageYears != profile.ageYears {
            settings.ageYears = profile.ageYears
        }
        if settings.profileSex != profile.sex {
            settings.profileSex = profile.sex
        }
        if settings.activityFactor != profile.activityFactor {
            settings.activityFactor = profile.activityFactor
        }
        if settings.weeklyWeightChangePercent != profile.weeklyChangePercent {
            settings.weeklyWeightChangePercent = profile.weeklyChangePercent
        }
    }

    private func syncServingRules(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        guard let remote = await loaded({
            try await self.remoteServingRules.rows(
                probe: { try await self.backend.nutrition.stamps(of: .servingRules, since: $0) },
                fetch: { try await self.backend.nutrition.servingRules(changedSince: nil) }
            )
        }, "Portionsregeln") else { return }
        guard let mark = passMarks.pending(FoodServingRule.self, remote: RemoteSignature.of(remote)) else { return }
        let failures = failureCount
        defer { passMarks.settle(FoodServingRule.self, mark, succeeded: failureCount == failures) }
        let (byID, localPrints) = MainThreadCost.measure("Abgleich Kalorien (Portionsregeln)") {
            let byID = fetched(FoodServingRule.self, \.id, in: modelContext)
            return (byID, byID.mapValues(Self.fingerprint(of:)))
        }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: localPrints,
            known: state.servingRules,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
            let rule = byID[id] ?? {
                let created = FoodServingRule(
                    key: payload.key, title: payload.title, defaultQuantity: payload.defaultQuantity,
                    unit: payload.unit, gramEquivalent: payload.gramEquivalent, updatedAt: payload.learnedAt
                )
                created.id = payload.id
                modelContext.insert(created)
                return created
            }()
            rule.key = payload.key
            rule.title = payload.title
            rule.defaultQuantity = payload.defaultQuantity
            rule.unit = payload.unit
            rule.gramEquivalent = payload.gramEquivalent
            rule.updatedAt = payload.learnedAt
            state.servingRules[id] = Self.fingerprint(of: payload)
        }

        for id in plan.deleteLocally {
            guard let rule = byID[id] else { continue }
            modelContext.delete(rule)
            state.servingRules[id] = nil
        }

        for id in plan.push {
            guard let rule = byID[id] else { continue }
            let payload = Self.payload(of: rule, ownerID: userID)
            await push(state: &state.servingRules, id: id, fingerprint: Self.fingerprint(of: payload)) {
                try await self.backend.nutrition.upsert(servingRules: [payload])
            }
        }

        for id in plan.deleteOnServer {
            guard var payload = remoteByID[id] else { continue }
            payload.deletedAt = Date()
            await push(state: &state.servingRules, id: id, fingerprint: nil) {
                try await self.backend.nutrition.upsert(servingRules: [payload])
            }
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
            print("[YuTrack] Abgleich Kalorien: Speichern fehlgeschlagen -- \(error)")
            return false
        }
    }

    private func fetched<Model: PersistentModel>(
        _ type: Model.Type,
        _ id: KeyPath<Model, UUID>,
        in modelContext: ModelContext
    ) -> [UUID: Model] {
        let all = (try? modelContext.fetch(FetchDescriptor<Model>())) ?? []
        return Dictionary(all.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
    }

    // Die Bremse gegen den schlimmsten Fall steht hier an einer Stelle statt siebenmal daneben.
    private func plan(
        local: [UUID: String],
        known: [UUID: String],
        remote: [UUID: String],
        remotelyDeleted: Set<UUID>,
        localCount: Int,
        remoteCount: Int
    ) -> ShoppingSyncPlanner.Plan? {
        let plan = ShoppingSyncPlanner.plan(
            local: local,
            known: known,
            remote: remote,
            remotelyDeleted: remotelyDeleted
        )

        tally.applied += plan.apply.count
        tally.removed += plan.deleteLocally.count + plan.deleteOnServer.count

        guard !ShoppingSyncPlanner.looksLikeDataLoss(plan, localCount: localCount, remoteCount: remoteCount) else {
            lastFailure = String(localized: "Der Abgleich haette alle Daten auf dem Server geloescht und wurde angehalten.")
            print("[YuTrack] Abgleich Kalorien angehalten: haette alles geloescht")
            return nil
        }
        return plan
    }

    private func loaded<T>(_ work: () async throws -> [T], _ what: String) async -> [T]? {
        do {
            return try await work()
        } catch {
            let reason = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            lastFailure = reason
            print("[YuTrack] Abgleich Kalorien (\(what)): \(reason)")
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
            lastFailure = (error as? BackendError)?.errorDescription ?? error.localizedDescription
            print("[YuTrack] Abgleich Kalorien: \(error.localizedDescription)")
        }
    }
}

// Beide Seiten bilden die Fingerabdruecke aus denselben Werten -- sonst sieht jeder Abgleich eine
// Aenderung, wo keine ist, und die Daten laufen im Kreis.
extension NutritionSyncEngine {
    private static func digest(_ parts: [String]) -> String {
        ShoppingSyncFingerprint.digest(parts)
    }

    private static func number(_ value: Double?) -> String {
        value.map { String(format: "%.3f", $0) } ?? ""
    }

    private static func moment(_ value: Date) -> String { String(Int(value.timeIntervalSince1970.rounded())) }

    fileprivate static func fingerprint(of log: FoodLog) -> String {
        digest([
            log.name, String(log.calories), moment(log.date), log.barcode ?? "",
            log.servingDescription ?? "", number(log.proteinGrams), number(log.fatGrams),
            number(log.carbohydrateGrams), log.icon ?? ""
        ])
    }

    fileprivate static func fingerprint(of payload: RemoteFoodLog) -> String {
        digest([
            payload.name, String(payload.calories), moment(payload.date), payload.barcode ?? "",
            payload.servingDescription ?? "", number(payload.proteinGrams), number(payload.fatGrams),
            number(payload.carbohydrateGrams), payload.icon ?? ""
        ])
    }

    fileprivate static func fingerprint(of log: WeightLog) -> String {
        digest([number(log.weightKilograms), moment(log.date), log.source])
    }

    fileprivate static func fingerprint(of payload: RemoteWeightLog) -> String {
        digest([number(payload.weightKilograms), moment(payload.date), payload.source])
    }

    fileprivate static func fingerprint(of status: FoodLogDayStatus) -> String {
        digest([moment(status.date), status.isComplete ? "1" : "0"])
    }

    fileprivate static func fingerprint(of payload: RemoteFoodLogDayStatus) -> String {
        digest([moment(payload.date), payload.isComplete ? "1" : "0"])
    }

    fileprivate static func fingerprint(of target: DailyCalorieTargetLog) -> String {
        digest([String(target.dayKey), moment(target.date), String(target.calories)])
    }

    fileprivate static func fingerprint(of payload: RemoteDailyCalorieTarget) -> String {
        digest([String(payload.dayKey), moment(payload.date), String(payload.calories)])
    }

    fileprivate static func fingerprint(of recipe: CustomFoodRecipe) -> String {
        digest([
            recipe.name, recipe.unitName, String(recipe.calories), number(recipe.proteinGrams),
            number(recipe.fatGrams), number(recipe.carbohydrateGrams), recipe.ingredientsJSON ?? ""
        ])
    }

    fileprivate static func fingerprint(of payload: RemoteCustomFoodRecipe) -> String {
        digest([
            payload.name, payload.unitName, String(payload.calories), number(payload.proteinGrams),
            number(payload.fatGrams), number(payload.carbohydrateGrams), payload.ingredientsJSON ?? ""
        ])
    }

    fileprivate static func fingerprint(of rule: FoodIconRule) -> String {
        digest([rule.key, rule.icon, rule.productName, rule.barcode ?? "", moment(rule.updatedAt)])
    }

    fileprivate static func fingerprint(of payload: RemoteFoodIconRule) -> String {
        digest([payload.key, payload.icon, payload.productName, payload.barcode ?? "", moment(payload.learnedAt)])
    }

    fileprivate static func fingerprint(of rule: FoodServingRule) -> String {
        digest([
            rule.key, rule.title, number(rule.defaultQuantity), rule.unit,
            number(rule.gramEquivalent), moment(rule.updatedAt)
        ])
    }

    fileprivate static func fingerprint(of payload: RemoteFoodServingRule) -> String {
        digest([
            payload.key, payload.title, number(payload.defaultQuantity), payload.unit,
            number(payload.gramEquivalent), moment(payload.learnedAt)
        ])
    }

    fileprivate static func payload(of log: FoodLog, ownerID: UUID) -> RemoteFoodLog {
        RemoteFoodLog(
            id: log.id, ownerID: ownerID, name: log.name, calories: log.calories, date: log.date,
            barcode: log.barcode, servingDescription: log.servingDescription,
            proteinGrams: log.proteinGrams, fatGrams: log.fatGrams,
            carbohydrateGrams: log.carbohydrateGrams, icon: log.icon,
            updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of log: WeightLog, ownerID: UUID) -> RemoteWeightLog {
        RemoteWeightLog(
            id: log.id, ownerID: ownerID, weightKilograms: log.weightKilograms, date: log.date,
            source: log.source, updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of status: FoodLogDayStatus, ownerID: UUID) -> RemoteFoodLogDayStatus {
        RemoteFoodLogDayStatus(
            id: status.id, ownerID: ownerID, date: status.date, isComplete: status.isComplete,
            updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of target: DailyCalorieTargetLog, ownerID: UUID) -> RemoteDailyCalorieTarget {
        RemoteDailyCalorieTarget(
            id: target.id, ownerID: ownerID, dayKey: target.dayKey, date: target.date,
            calories: target.calories, createdAt: target.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of recipe: CustomFoodRecipe, ownerID: UUID) -> RemoteCustomFoodRecipe {
        RemoteCustomFoodRecipe(
            id: recipe.id, ownerID: ownerID, name: recipe.name, unitName: recipe.unitName,
            calories: recipe.calories, proteinGrams: recipe.proteinGrams, fatGrams: recipe.fatGrams,
            carbohydrateGrams: recipe.carbohydrateGrams, ingredientsJSON: recipe.ingredientsJSON,
            createdAt: recipe.createdAt, updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of rule: FoodIconRule, ownerID: UUID) -> RemoteFoodIconRule {
        RemoteFoodIconRule(
            id: rule.id, ownerID: ownerID, key: rule.key, icon: rule.icon,
            productName: rule.productName, barcode: rule.barcode, learnedAt: rule.updatedAt,
            updatedAt: Date(), deletedAt: nil
        )
    }

    fileprivate static func payload(of rule: FoodServingRule, ownerID: UUID) -> RemoteFoodServingRule {
        RemoteFoodServingRule(
            id: rule.id, ownerID: ownerID, key: rule.key, title: rule.title,
            defaultQuantity: rule.defaultQuantity, unit: rule.unit,
            gramEquivalent: rule.gramEquivalent, learnedAt: rule.updatedAt,
            updatedAt: Date(), deletedAt: nil
        )
    }
}
