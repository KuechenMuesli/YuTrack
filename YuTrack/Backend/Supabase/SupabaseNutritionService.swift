import Foundation

// Die Spaltennamen der Ernaehrungstabellen -- wie ueberall bleiben sie in diesem Ordner. Jede
// Zeile kodiert ihre leeren Felder von Hand als `null`: Swift laesst `nil` sonst weg, und ein
// Upsert aendert keine Spalte, die er nicht bekommt. `updated_at` fehlt in den Kodierungen
// absichtlich -- das setzt der Server.
nonisolated struct SupabaseFoodLogRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(calories, forKey: .calories)
        try container.encode(date, forKey: .date)
        try container.encode(barcode, forKey: .barcode)
        try container.encode(serving_description, forKey: .serving_description)
        try container.encode(protein_grams, forKey: .protein_grams)
        try container.encode(fat_grams, forKey: .fat_grams)
        try container.encode(carbohydrate_grams, forKey: .carbohydrate_grams)
        try container.encode(icon, forKey: .icon)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var calories: Int
    var date: Date
    var barcode: String?
    var serving_description: String?
    var protein_grams: Double?
    var fat_grams: Double?
    var carbohydrate_grams: Double?
    var icon: String?
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFoodLog) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        calories = value.calories
        date = value.date
        barcode = value.barcode
        serving_description = value.servingDescription
        protein_grams = value.proteinGrams
        fat_grams = value.fatGrams
        carbohydrate_grams = value.carbohydrateGrams
        icon = value.icon
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFoodLog {
        RemoteFoodLog(
            id: id, ownerID: owner_id, name: name, calories: calories, date: date,
            barcode: barcode, servingDescription: serving_description,
            proteinGrams: protein_grams, fatGrams: fat_grams,
            carbohydrateGrams: carbohydrate_grams, icon: icon,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseWeightLogRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(weight_kilograms, forKey: .weight_kilograms)
        try container.encode(date, forKey: .date)
        try container.encode(source, forKey: .source)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var weight_kilograms: Double
    var date: Date
    var source: String
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteWeightLog) {
        id = value.id
        owner_id = value.ownerID
        weight_kilograms = value.weightKilograms
        date = value.date
        source = value.source
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteWeightLog {
        RemoteWeightLog(
            id: id, ownerID: owner_id, weightKilograms: weight_kilograms, date: date,
            source: source, updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseDayStatusRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(date, forKey: .date)
        try container.encode(is_complete, forKey: .is_complete)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var date: Date
    var is_complete: Bool
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFoodLogDayStatus) {
        id = value.id
        owner_id = value.ownerID
        date = value.date
        is_complete = value.isComplete
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFoodLogDayStatus {
        RemoteFoodLogDayStatus(
            id: id, ownerID: owner_id, date: date, isComplete: is_complete,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseCalorieTargetRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(day_key, forKey: .day_key)
        try container.encode(date, forKey: .date)
        try container.encode(calories, forKey: .calories)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var day_key: Int64
    var date: Date
    var calories: Int
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteDailyCalorieTarget) {
        id = value.id
        owner_id = value.ownerID
        day_key = value.dayKey
        date = value.date
        calories = value.calories
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteDailyCalorieTarget {
        RemoteDailyCalorieTarget(
            id: id, ownerID: owner_id, dayKey: day_key, date: date, calories: calories,
            createdAt: created_at, updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseRecipeRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(unit_name, forKey: .unit_name)
        try container.encode(calories, forKey: .calories)
        try container.encode(protein_grams, forKey: .protein_grams)
        try container.encode(fat_grams, forKey: .fat_grams)
        try container.encode(carbohydrate_grams, forKey: .carbohydrate_grams)
        try container.encode(ingredients_json, forKey: .ingredients_json)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var unit_name: String
    var calories: Int
    var protein_grams: Double?
    var fat_grams: Double?
    var carbohydrate_grams: Double?
    var ingredients_json: String?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteCustomFoodRecipe) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        unit_name = value.unitName
        calories = value.calories
        protein_grams = value.proteinGrams
        fat_grams = value.fatGrams
        carbohydrate_grams = value.carbohydrateGrams
        ingredients_json = value.ingredientsJSON
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteCustomFoodRecipe {
        RemoteCustomFoodRecipe(
            id: id, ownerID: owner_id, name: name, unitName: unit_name, calories: calories,
            proteinGrams: protein_grams, fatGrams: fat_grams, carbohydrateGrams: carbohydrate_grams,
            ingredientsJSON: ingredients_json, createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseIconRuleRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(key, forKey: .key)
        try container.encode(icon, forKey: .icon)
        try container.encode(product_name, forKey: .product_name)
        try container.encode(barcode, forKey: .barcode)
        try container.encode(learned_at, forKey: .learned_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var key: String
    var icon: String
    var product_name: String
    var barcode: String?
    var learned_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFoodIconRule) {
        id = value.id
        owner_id = value.ownerID
        key = value.key
        icon = value.icon
        product_name = value.productName
        barcode = value.barcode
        learned_at = value.learnedAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFoodIconRule {
        RemoteFoodIconRule(
            id: id, ownerID: owner_id, key: key, icon: icon, productName: product_name,
            barcode: barcode, learnedAt: learned_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseServingRuleRow: Codable, Sendable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(key, forKey: .key)
        try container.encode(title, forKey: .title)
        try container.encode(default_quantity, forKey: .default_quantity)
        try container.encode(unit, forKey: .unit)
        try container.encode(gram_equivalent, forKey: .gram_equivalent)
        try container.encode(learned_at, forKey: .learned_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var key: String
    var title: String
    var default_quantity: Double
    var unit: String
    var gram_equivalent: Double?
    var learned_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFoodServingRule) {
        id = value.id
        owner_id = value.ownerID
        key = value.key
        title = value.title
        default_quantity = value.defaultQuantity
        unit = value.unit
        gram_equivalent = value.gramEquivalent
        learned_at = value.learnedAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFoodServingRule {
        RemoteFoodServingRule(
            id: id, ownerID: owner_id, key: key, title: title, defaultQuantity: default_quantity,
            unit: unit, gramEquivalent: gram_equivalent, learnedAt: learned_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseNutritionProfileRow: Codable, Sendable {
    // `updated_at` fehlt beim Senden absichtlich -- das setzt der Server.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(user_id, forKey: .user_id)
        try container.encode(target_weight_kg, forKey: .target_weight_kg)
        try container.encode(height_cm, forKey: .height_cm)
        try container.encode(age_years, forKey: .age_years)
        try container.encode(sex, forKey: .sex)
        try container.encode(activity_factor, forKey: .activity_factor)
        try container.encode(weekly_change_percent, forKey: .weekly_change_percent)
    }

    var user_id: UUID
    var target_weight_kg: Double
    var height_cm: Double
    var age_years: Int
    var sex: String
    var activity_factor: Double
    var weekly_change_percent: Double?
    var updated_at: Date?

    init(_ value: RemoteNutritionProfile) {
        user_id = value.ownerID
        target_weight_kg = value.targetWeightKilograms
        height_cm = value.heightCentimeters
        age_years = value.ageYears
        sex = value.sex
        activity_factor = value.activityFactor
        weekly_change_percent = value.weeklyChangePercent
        updated_at = nil
    }

    var remote: RemoteNutritionProfile {
        RemoteNutritionProfile(
            ownerID: user_id,
            targetWeightKilograms: target_weight_kg,
            heightCentimeters: height_cm,
            ageYears: age_years,
            sex: sex,
            activityFactor: activity_factor,
            weeklyChangePercent: weekly_change_percent ?? 0,
            updatedAt: updated_at ?? Date.distantPast
        )
    }
}

nonisolated struct SupabaseNutritionService: NutritionSyncService {
    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func foodLogs(changedSince: Date?) async throws -> [RemoteFoodLog] {
        try await fetch(SupabaseFoodLogRow.self, from: "food_logs", changedSince: changedSince).map(\.remote)
    }

    func weightLogs(changedSince: Date?) async throws -> [RemoteWeightLog] {
        try await fetch(SupabaseWeightLogRow.self, from: "weight_logs", changedSince: changedSince).map(\.remote)
    }

    func dayStatuses(changedSince: Date?) async throws -> [RemoteFoodLogDayStatus] {
        try await fetch(SupabaseDayStatusRow.self, from: "food_log_day_statuses", changedSince: changedSince).map(\.remote)
    }

    func calorieTargets(changedSince: Date?) async throws -> [RemoteDailyCalorieTarget] {
        try await fetch(SupabaseCalorieTargetRow.self, from: "daily_calorie_targets", changedSince: changedSince).map(\.remote)
    }

    func recipes(changedSince: Date?) async throws -> [RemoteCustomFoodRecipe] {
        try await fetch(SupabaseRecipeRow.self, from: "custom_food_recipes", changedSince: changedSince).map(\.remote)
    }

    func iconRules(changedSince: Date?) async throws -> [RemoteFoodIconRule] {
        try await fetch(SupabaseIconRuleRow.self, from: "food_icon_rules", changedSince: changedSince).map(\.remote)
    }

    func servingRules(changedSince: Date?) async throws -> [RemoteFoodServingRule] {
        try await fetch(SupabaseServingRuleRow.self, from: "food_serving_rules", changedSince: changedSince).map(\.remote)
    }

    func upsert(foodLogs: [RemoteFoodLog]) async throws {
        try await upsert(foodLogs.map(SupabaseFoodLogRow.init), into: "food_logs")
    }

    func upsert(weightLogs: [RemoteWeightLog]) async throws {
        try await upsert(weightLogs.map(SupabaseWeightLogRow.init), into: "weight_logs")
    }

    func upsert(dayStatuses: [RemoteFoodLogDayStatus]) async throws {
        try await upsert(dayStatuses.map(SupabaseDayStatusRow.init), into: "food_log_day_statuses")
    }

    func upsert(calorieTargets: [RemoteDailyCalorieTarget]) async throws {
        try await upsert(calorieTargets.map(SupabaseCalorieTargetRow.init), into: "daily_calorie_targets")
    }

    func upsert(recipes: [RemoteCustomFoodRecipe]) async throws {
        try await upsert(recipes.map(SupabaseRecipeRow.init), into: "custom_food_recipes")
    }

    func upsert(iconRules: [RemoteFoodIconRule]) async throws {
        try await upsert(iconRules.map(SupabaseIconRuleRow.init), into: "food_icon_rules")
    }

    func upsert(servingRules: [RemoteFoodServingRule]) async throws {
        try await upsert(servingRules.map(SupabaseServingRuleRow.init), into: "food_serving_rules")
    }

    func nutritionProfile() async throws -> RemoteNutritionProfile? {
        try await fetch(SupabaseNutritionProfileRow.self, from: "nutrition_profiles", changedSince: nil)
            .first?
            .remote
    }

    func upsert(nutritionProfile: RemoteNutritionProfile) async throws {
        try await upsert([SupabaseNutritionProfileRow(nutritionProfile)], into: "nutrition_profiles")
    }

    func markDeleted(_ ids: [UUID], of kind: NutritionRecordKind) async throws {
        try await transport.markDeleted(ids, in: Self.table(for: kind), accessToken: try await sessions.accessToken())
    }

    func stamps(of kind: NutritionRecordKind, since: Date) async throws -> [RemoteRowStamp] {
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

    private static func table(for kind: NutritionRecordKind) -> String {
        switch kind {
        case .foodLogs: "food_logs"
        case .weightLogs: "weight_logs"
        case .dayStatuses: "food_log_day_statuses"
        case .calorieTargets: "daily_calorie_targets"
        case .recipes: "custom_food_recipes"
        case .iconRules: "food_icon_rules"
        case .servingRules: "food_serving_rules"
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

    // In Haeppchen: eine abgewiesene Zeile darf die uebrigen nicht mitreissen.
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
