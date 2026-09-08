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
    private var scheduledSync: Task<Void, Never>?

    private(set) var lastFailure: String?

    private var tally = (pushed: 0, applied: 0, removed: 0)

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

        state.save(for: userID)
        try? modelContext.save()

        // Ein stummer Abgleich sieht aus wie ein gelungener. Nur melden, wenn sich etwas bewegt
        // hat -- alle acht Sekunden eine Zeile "nichts zu tun" waere Rauschen.
        if tally != (0, 0, 0) {
            print("[YuTrack] Abgleich Kalorien: \(tally.pushed) hoch, \(tally.applied) herunter, \(tally.removed) entfernt")
        }
    }

    private func syncFoodLogs(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        let byID = fetched(FoodLog.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.foodLogs(changedSince: nil) }, "Mahlzeiten") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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

        for id in plan.deleteLocally {
            guard let log = byID[id] else { continue }
            modelContext.delete(log)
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

    private func syncWeightLogs(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        let byID = fetched(WeightLog.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.weightLogs(changedSince: nil) }, "Gewicht") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
            known: state.weightLogs,
            remote: remoteByID.filter { !$0.value.isDeleted }.mapValues(Self.fingerprint(of:)),
            remotelyDeleted: Set(remote.filter(\.isDeleted).map(\.id)),
            localCount: byID.count,
            remoteCount: remoteByID.count
        ) else { return }

        for id in plan.apply {
            guard let payload = remoteByID[id] else { continue }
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
        let byID = fetched(FoodLogDayStatus.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.dayStatuses(changedSince: nil) }, "Tagesstatus") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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
        let byID = fetched(DailyCalorieTargetLog.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.calorieTargets(changedSince: nil) }, "Kalorienziele") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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
        let byID = fetched(CustomFoodRecipe.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.recipes(changedSince: nil) }, "Rezepte") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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
        let byID = fetched(FoodIconRule.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.iconRules(changedSince: nil) }, "Symbolregeln") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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

    private func syncServingRules(userID: UUID, state: inout NutritionSyncState, in modelContext: ModelContext) async {
        let byID = fetched(FoodServingRule.self, \.id, in: modelContext)
        guard let remote = await loaded({ try await self.backend.nutrition.servingRules(changedSince: nil) }, "Portionsregeln") else { return }
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        guard let plan = plan(
            local: byID.mapValues(Self.fingerprint(of:)),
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
        SHA256.hash(data: Data(parts.joined(separator: "\u{1E}").utf8))
            .map { String(format: "%02x", $0) }.joined()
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
