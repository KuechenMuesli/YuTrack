import Foundation
import SwiftData

// Wie beim Einkauf und bei den Finanzen: die Kalorien ziehen aus dem iCloud-gespiegelten Speicher
// in einen eigenen, rein lokalen um. Der alte Speicher wird nicht angeruehrt und bleibt liegen.
@MainActor
enum NutritionStoreMigration {
    private static let completedKey = "nutritionStoreMigrationCompleted"

    static func runIfNeeded(into container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: completedKey) else { return }
        guard FileManager.default.fileExists(atPath: YuTrackModelContainer.legacyStoreURL.path(percentEncoded: false)) else {
            UserDefaults.standard.set(true, forKey: completedKey)
            return
        }

        do {
            let legacy = try legacyContainer()
            let source = ModelContext(legacy)
            let target = ModelContext(container)

            let moved = copy(from: source, to: target)
            try target.save()

            UserDefaults.standard.set(true, forKey: completedKey)
            print("[YuTrack] Kalorien umgezogen: \(moved.logs) Mahlzeiten, \(moved.weights) Gewichte, \(moved.targets) Ziele, \(moved.recipes) Rezepte, \(moved.rules) Regeln")
        } catch {
            // Nicht als erledigt vermerken: beim naechsten Start noch einmal versuchen.
            print("[YuTrack] Umzug der Kalorien fehlgeschlagen: \(error)")
        }
    }

    // Gelesen wird aus einer Kopie: die Datei ist vom laufenden Container schon geoeffnet, und
    // zwei Zugriffe auf dieselbe SQLite-Datei sind der zuverlaessige Weg in eine Sperre.
    private static func legacyContainer() throws -> ModelContainer {
        let copyURL = try copyOfLegacyStore()
        let schema = Schema(YuTrackModelContainer.nutritionModels)
        let configuration = ModelConfiguration("legacyNutrition", schema: schema, url: copyURL, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func copyOfLegacyStore() throws -> URL {
        let source = YuTrackModelContainer.legacyStoreURL
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "nutrition-migration", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let target = directory.appending(path: source.lastPathComponent)
        // Die Begleitdateien gehoeren dazu, sonst fehlt alles, was noch im Journal steht.
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: source.path(percentEncoded: false) + suffix)
            guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
            try FileManager.default.copyItem(
                at: from,
                to: URL(fileURLWithPath: target.path(percentEncoded: false) + suffix)
            )
        }
        return target
    }

    private struct Counts {
        var logs = 0
        var weights = 0
        var targets = 0
        var recipes = 0
        var rules = 0
    }

    private static func copy(from source: ModelContext, to target: ModelContext) -> Counts {
        var counts = Counts()

        // Schon vorhandene Kennungen ueberspringen: der Umzug muss sich wiederholen lassen, ohne
        // zu verdoppeln -- er kann beim ersten Versuch mittendrin abgebrochen sein.
        let existingLogs = Set(((try? target.fetch(FetchDescriptor<FoodLog>())) ?? []).map(\.id))
        for log in (try? source.fetch(FetchDescriptor<FoodLog>())) ?? [] where !existingLogs.contains(log.id) {
            let copy = FoodLog(
                name: log.name, calories: log.calories, date: log.date, barcode: log.barcode,
                servingDescription: log.servingDescription, proteinGrams: log.proteinGrams,
                fatGrams: log.fatGrams, carbohydrateGrams: log.carbohydrateGrams, icon: log.icon
            )
            copy.id = log.id
            copy.healthSyncFingerprint = log.healthSyncFingerprint
            target.insert(copy)
            counts.logs += 1
        }

        let existingWeights = Set(((try? target.fetch(FetchDescriptor<WeightLog>())) ?? []).map(\.id))
        for weight in (try? source.fetch(FetchDescriptor<WeightLog>())) ?? [] where !existingWeights.contains(weight.id) {
            let copy = WeightLog(weightKilograms: weight.weightKilograms, date: weight.date, source: weight.source)
            copy.id = weight.id
            copy.healthSyncFingerprint = weight.healthSyncFingerprint
            target.insert(copy)
            counts.weights += 1
        }

        let existingStatuses = Set(((try? target.fetch(FetchDescriptor<FoodLogDayStatus>())) ?? []).map(\.id))
        for status in (try? source.fetch(FetchDescriptor<FoodLogDayStatus>())) ?? [] where !existingStatuses.contains(status.id) {
            let copy = FoodLogDayStatus(date: status.date, isComplete: status.isComplete)
            copy.id = status.id
            target.insert(copy)
        }

        let existingTargets = Set(((try? target.fetch(FetchDescriptor<DailyCalorieTargetLog>())) ?? []).map(\.id))
        for entry in (try? source.fetch(FetchDescriptor<DailyCalorieTargetLog>())) ?? [] where !existingTargets.contains(entry.id) {
            let copy = DailyCalorieTargetLog(date: entry.date, calories: entry.calories)
            copy.id = entry.id
            copy.dayKey = entry.dayKey
            copy.createdAt = entry.createdAt
            copy.updatedAt = entry.updatedAt
            target.insert(copy)
            counts.targets += 1
        }

        let existingRecipes = Set(((try? target.fetch(FetchDescriptor<CustomFoodRecipe>())) ?? []).map(\.id))
        for recipe in (try? source.fetch(FetchDescriptor<CustomFoodRecipe>())) ?? [] where !existingRecipes.contains(recipe.id) {
            let copy = CustomFoodRecipe(
                name: recipe.name, unitName: recipe.unitName, calories: recipe.calories,
                proteinGrams: recipe.proteinGrams, fatGrams: recipe.fatGrams,
                carbohydrateGrams: recipe.carbohydrateGrams, createdAt: recipe.createdAt
            )
            copy.id = recipe.id
            copy.ingredientsJSON = recipe.ingredientsJSON
            target.insert(copy)
            counts.recipes += 1
        }

        // Die gelernten Regeln kommen mit: ohne sie faengt die App beim Einordnen und beim
        // Vorschlagen von Portionen wieder bei null an.
        let existingIcons = Set(((try? target.fetch(FetchDescriptor<FoodIconRule>())) ?? []).map(\.id))
        for rule in (try? source.fetch(FetchDescriptor<FoodIconRule>())) ?? [] where !existingIcons.contains(rule.id) {
            let copy = FoodIconRule(
                key: rule.key, icon: rule.icon, productName: rule.productName,
                barcode: rule.barcode, updatedAt: rule.updatedAt
            )
            copy.id = rule.id
            target.insert(copy)
            counts.rules += 1
        }

        let existingServings = Set(((try? target.fetch(FetchDescriptor<FoodServingRule>())) ?? []).map(\.id))
        for rule in (try? source.fetch(FetchDescriptor<FoodServingRule>())) ?? [] where !existingServings.contains(rule.id) {
            let copy = FoodServingRule(
                key: rule.key, title: rule.title, defaultQuantity: rule.defaultQuantity,
                unit: rule.unit, gramEquivalent: rule.gramEquivalent, updatedAt: rule.updatedAt
            )
            copy.id = rule.id
            target.insert(copy)
            counts.rules += 1
        }

        return counts
    }
}
