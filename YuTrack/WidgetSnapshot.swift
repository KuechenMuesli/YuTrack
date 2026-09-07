import Foundation
import SwiftData
import WidgetKit

struct YuTrackWidgetSnapshot: Codable {
    struct CalorieState: Codable {
        var day: Date
        var consumed: Int
        var goal: Int
        var protein: Double
        var proteinGoal: Double
        var fat: Double
        var fatGoal: Double
        var carbohydrates: Double
        var carbohydrateGoal: Double
    }

    struct ShoppingEntry: Codable {
        var id: UUID
        var name: String
        var quantityText: String
        var isQuantityOne: Bool
        var categoryName: String
    }

    struct ShoppingState: Codable {
        var listName: String
        var openCount: Int
        var completedCount: Int
        var entries: [ShoppingEntry]
        var listID: UUID?
    }

    var updatedAt: Date
    var themeID: String
    var calories: CalorieState
    var shopping: ShoppingState
    var shoppingLists: [ShoppingState]?
}

enum YuTrackWidgetSnapshotStore {
    static let snapshotKey = "widgetSnapshot"
    static let maximumShoppingEntries = 12
    static let maximumShoppingLists = 12

    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: YuTrackModelContainer.appGroupIdentifier)
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func write(_ snapshot: YuTrackWidgetSnapshot) {
        guard let sharedDefaults, let data = try? encoder().encode(snapshot) else { return }
        sharedDefaults.set(data, forKey: snapshotKey)
    }
}

enum YuTrackWidgetSnapshotWriter {
    @MainActor
    private static let targetsCache = NutritionTargetsCache()
    @MainActor
    private static var scheduledRefresh: Task<Void, Never>?

    @MainActor
    static func refresh() {
        refresh(in: ModelContext(YuTrackModelContainer.shared))
    }

    @MainActor
    static func refresh(in context: ModelContext) {
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
        write(in: context)
    }

    // Der Abgleich geteilter Listen meldet jede empfangene Aenderung einzeln, und ein
    // Schnappschuss liest dabei den gesamten Ernaehrungs- und Einkaufsbestand. Diese
    // Aufrufe fallen deshalb zu einem einzigen Schreibvorgang zusammen. Wer den Schnappschuss
    // sofort braucht -- Intents und der Wechsel in den Hintergrund, wo der Prozess gleich
    // darauf endet --, nimmt weiterhin `refresh(in:)`.
    @MainActor
    static func refreshSoon(in context: ModelContext) {
        scheduledRefresh?.cancel()
        scheduledRefresh = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            scheduledRefresh = nil
            write(in: context)
        }
    }

    @MainActor
    private static func write(in context: ModelContext) {
        guard let snapshot = makeSnapshot(in: context) else { return }
        YuTrackWidgetSnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    @MainActor
    private static func makeSnapshot(in context: ModelContext) -> YuTrackWidgetSnapshot? {
        guard let foodLogs = try? context.fetch(FetchDescriptor<FoodLog>()),
              let weightLogs = try? context.fetch(FetchDescriptor<WeightLog>()),
              let dayStatuses = try? context.fetch(FetchDescriptor<FoodLogDayStatus>()) else {
            return nil
        }

        var settingsDescriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        settingsDescriptor.fetchLimit = 1
        let settings = (try? context.fetch(settingsDescriptor))?.first

        let profile = NutritionGoalProfile(
            targetWeightKilograms: settings?.targetWeightKilograms ?? 0,
            heightCentimeters: settings?.heightCentimeters ?? 0,
            ageYears: settings?.ageYears ?? 0,
            sex: ProfileSex(rawValue: settings?.profileSex ?? "") ?? .other,
            activityFactor: settings?.activityFactor ?? ActivityLevel.light.factor
        )

        // Ueber `NutritionTargetsCache`, nicht direkt: die Berechnung laeuft ueber bis zu ein
        // Jahr Gewichts- und Kalorienhistorie und lief hier bei jedem Schnappschuss erneut --
        // auch dann, wenn nur ein Einkaufsartikel abgehakt wurde.
        let targets = targetsCache.targets(
            fingerprint: NutritionTargetsFingerprint.make(
                profile: profile,
                weightLogs: weightLogs,
                foodLogs: foodLogs,
                dayStatuses: dayStatuses
            )
        ) {
            NutritionTargetCalculator().targets(
                profile: profile,
                weightLogs: weightLogs,
                foodLogs: foodLogs,
                dayStatuses: dayStatuses
            )
        }

        let today = Calendar.current.startOfDay(for: Date())
        let todaysLogs = foodLogs.filter { Calendar.current.isDate($0.date, inSameDayAs: today) }

        let calories = YuTrackWidgetSnapshot.CalorieState(
            day: today,
            consumed: todaysLogs.reduce(0) { $0 + $1.calories },
            goal: targets.calories,
            protein: todaysLogs.reduce(0) { $0 + ($1.proteinGrams ?? 0) },
            proteinGoal: targets.proteinGrams,
            fat: todaysLogs.reduce(0) { $0 + ($1.fatGrams ?? 0) },
            fatGoal: targets.fatGrams,
            carbohydrates: todaysLogs.reduce(0) { $0 + ($1.carbohydrateGrams ?? 0) },
            carbohydrateGoal: targets.carbohydrateGrams
        )

        let defaultList = ShoppingDefaultsResolver.resolveDefaultList(in: context)
        let allLists = ((try? context.fetch(
            FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? [defaultList])
            .prefix(YuTrackWidgetSnapshotStore.maximumShoppingLists)

        return YuTrackWidgetSnapshot(
            updatedAt: Date(),
            themeID: (settings?.theme ?? .standard).rawValue,
            calories: calories,
            shopping: shoppingState(of: defaultList),
            shoppingLists: allLists.map(shoppingState(of:))
        )
    }

    @MainActor
    private static func shoppingState(of list: ShoppingList) -> YuTrackWidgetSnapshot.ShoppingState {
        let items = list.items
        let categoryOrder = (list.layout?.categories ?? [])
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.name)

        let openItems = items
            .filter { !$0.isCompleted }
            .sorted { first, second in
                let firstIndex = categoryOrder.firstIndex(of: first.categoryName) ?? Int.max
                let secondIndex = categoryOrder.firstIndex(of: second.categoryName) ?? Int.max
                if firstIndex != secondIndex {
                    return firstIndex < secondIndex
                }
                return first.createdAt > second.createdAt
            }

        let entries = openItems
            .prefix(YuTrackWidgetSnapshotStore.maximumShoppingEntries)
            .map { item in
                YuTrackWidgetSnapshot.ShoppingEntry(
                    id: item.id,
                    name: item.name,
                    quantityText: ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit),
                    isQuantityOne: item.quantity == 1,
                    categoryName: item.categoryName
                )
            }

        return YuTrackWidgetSnapshot.ShoppingState(
            listName: list.name,
            openCount: openItems.count,
            completedCount: items.filter(\.isCompleted).count,
            entries: Array(entries),
            listID: list.id
        )
    }
}
