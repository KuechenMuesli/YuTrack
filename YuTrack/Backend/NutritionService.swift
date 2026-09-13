import Foundation

// Auch die Kalorien sprechen nur mit einem Protokoll. Sie gehoeren einer Person: keine
// Mitglieder, keine Freigabe -- die Richtlinien in der Datenbank fragen genau das ab.
nonisolated enum NutritionRecordKind: Sendable {
    case foodLogs
    case weightLogs
    case dayStatuses
    case calorieTargets
    case recipes
    case iconRules
    case servingRules
}

nonisolated protocol NutritionSyncService: Sendable {
    func foodLogs(changedSince: Date?) async throws -> [RemoteFoodLog]
    func weightLogs(changedSince: Date?) async throws -> [RemoteWeightLog]
    func dayStatuses(changedSince: Date?) async throws -> [RemoteFoodLogDayStatus]
    func calorieTargets(changedSince: Date?) async throws -> [RemoteDailyCalorieTarget]
    func recipes(changedSince: Date?) async throws -> [RemoteCustomFoodRecipe]
    func iconRules(changedSince: Date?) async throws -> [RemoteFoodIconRule]
    func servingRules(changedSince: Date?) async throws -> [RemoteFoodServingRule]
    func nutritionProfile() async throws -> RemoteNutritionProfile?

    func upsert(foodLogs: [RemoteFoodLog]) async throws
    func upsert(weightLogs: [RemoteWeightLog]) async throws
    func upsert(dayStatuses: [RemoteFoodLogDayStatus]) async throws
    func upsert(calorieTargets: [RemoteDailyCalorieTarget]) async throws
    func upsert(recipes: [RemoteCustomFoodRecipe]) async throws
    func upsert(iconRules: [RemoteFoodIconRule]) async throws
    func upsert(servingRules: [RemoteFoodServingRule]) async throws
    func upsert(nutritionProfile: RemoteNutritionProfile) async throws

    func markDeleted(_ ids: [UUID], of kind: NutritionRecordKind) async throws

    // Nur Kennung und Zeitstempel der Zeilen ab einem Zeitpunkt: die Sonde, mit der der Takt
    // entscheidet, ob er die Tabelle ueberhaupt noch einmal holen muss.
    func stamps(of kind: NutritionRecordKind, since: Date) async throws -> [RemoteRowStamp]
}

nonisolated struct UnconfiguredNutritionSyncService: NutritionSyncService {
    func foodLogs(changedSince: Date?) async throws -> [RemoteFoodLog] { throw BackendError.notConfigured }
    func weightLogs(changedSince: Date?) async throws -> [RemoteWeightLog] { throw BackendError.notConfigured }
    func dayStatuses(changedSince: Date?) async throws -> [RemoteFoodLogDayStatus] { throw BackendError.notConfigured }
    func calorieTargets(changedSince: Date?) async throws -> [RemoteDailyCalorieTarget] { throw BackendError.notConfigured }
    func recipes(changedSince: Date?) async throws -> [RemoteCustomFoodRecipe] { throw BackendError.notConfigured }
    func iconRules(changedSince: Date?) async throws -> [RemoteFoodIconRule] { throw BackendError.notConfigured }
    func servingRules(changedSince: Date?) async throws -> [RemoteFoodServingRule] { throw BackendError.notConfigured }
    func nutritionProfile() async throws -> RemoteNutritionProfile? { throw BackendError.notConfigured }

    func upsert(foodLogs: [RemoteFoodLog]) async throws { throw BackendError.notConfigured }
    func upsert(weightLogs: [RemoteWeightLog]) async throws { throw BackendError.notConfigured }
    func upsert(dayStatuses: [RemoteFoodLogDayStatus]) async throws { throw BackendError.notConfigured }
    func upsert(calorieTargets: [RemoteDailyCalorieTarget]) async throws { throw BackendError.notConfigured }
    func upsert(recipes: [RemoteCustomFoodRecipe]) async throws { throw BackendError.notConfigured }
    func upsert(iconRules: [RemoteFoodIconRule]) async throws { throw BackendError.notConfigured }
    func upsert(servingRules: [RemoteFoodServingRule]) async throws { throw BackendError.notConfigured }
    func upsert(nutritionProfile: RemoteNutritionProfile) async throws { throw BackendError.notConfigured }

    func markDeleted(_ ids: [UUID], of kind: NutritionRecordKind) async throws { throw BackendError.notConfigured }
    func stamps(of kind: NutritionRecordKind, since: Date) async throws -> [RemoteRowStamp] { throw BackendError.notConfigured }
}
