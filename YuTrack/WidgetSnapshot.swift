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

    // Neu und deshalb optional: ein Widget kann aelter sein als die App, die den Schnappschuss
    // schreibt -- ein Pflichtfeld liesse das Decodieren dort scheitern.
    struct FinanceBudgetState: Codable {
        var id: UUID
        var name: String
        var spent: Double
        var limit: Double
        var periodTitle: String
    }

    struct FinanceState: Codable {
        // Stehen die Finanzen hinter Face ID, traegt der Schnappschuss **keine** Zahlen. Er liegt
        // im geteilten Container, den die Extension jederzeit lesen kann; ein Saldo darin haette
        // die Sperre ausgehebelt, bevor ueberhaupt ein Widget ihn zeichnet.
        var isLocked: Bool
        var income: Double
        var expenses: Double
        var budgets: [FinanceBudgetState]
    }

    var updatedAt: Date
    var themeID: String
    var calories: CalorieState
    var shopping: ShoppingState
    var shoppingLists: [ShoppingState]?
    var finance: FinanceState?
    // Ob die bezahlten Bereiche gerade gesperrt sind. Optional wie jedes neue Feld: Widget und App
    // sind zwischen zwei Installationen verschieden alt, und ein Pflichtfeld zerbraeche das
    // Decodieren. Fehlt es, gilt nicht gesperrt -- im Zweifel offen.
    //
    // Ist es gesetzt, stehen in `calories` und `finance` **keine Zahlen**: der Schnappschuss liegt
    // im geteilten Container, den die Extension jederzeit lesen kann -- dieselbe Ueberlegung wie
    // bei `finance.isLocked`. Der Einkauf bleibt vollstaendig, er ist der kostenlose Teil.
    var requiresPro: Bool?
}

enum YuTrackWidgetSnapshotStore {
    static let snapshotKey = "widgetSnapshot"
    static let maximumShoppingEntries = 12
    static let maximumShoppingLists = 12
    static let maximumFinanceBudgets = 8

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
            activityFactor: settings?.activityFactor ?? ActivityLevel.light.factor,
            weeklyChangePercent: settings?.weeklyWeightChangePercent ?? 0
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
        // Ohne Berechtigung stehen hier Nullen und keine Zahlen: die Datei liegt im geteilten
        // Container, den die Extension jederzeit lesen kann -- ein Widget, das erst beim Zeichnen
        // entscheidet, haette den Wert vorher schon preisgegeben.
        let requiresPro = ProEntitlement.current.blocksPaidFeatures

        let calories = requiresPro
            ? YuTrackWidgetSnapshot.CalorieState(
                day: today, consumed: 0, goal: 0,
                protein: 0, proteinGoal: 0,
                fat: 0, fatGoal: 0,
                carbohydrates: 0, carbohydrateGoal: 0
            )
            : YuTrackWidgetSnapshot.CalorieState(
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
            shoppingLists: allLists.map(shoppingState(of:)),
            finance: financeState(in: context, settings: settings, requiresPro: requiresPro),
            requiresPro: requiresPro
        )
    }

    // Sind die Finanzen hinter Face ID, wird hier **nichts** geschrieben. Der Schnappschuss liegt
    // im geteilten Container und ist fuer die Extension jederzeit lesbar; ein Saldo darin haette
    // die Sperre schon vor dem ersten gezeichneten Widget ausgehebelt.
    @MainActor
    private static func financeState(
        in context: ModelContext,
        settings: UserSettings?,
        requiresPro: Bool
    ) -> YuTrackWidgetSnapshot.FinanceState {
        guard !requiresPro else {
            return YuTrackWidgetSnapshot.FinanceState(isLocked: true, income: 0, expenses: 0, budgets: [])
        }
        guard settings?.financeRequiresBiometrics != true else {
            return YuTrackWidgetSnapshot.FinanceState(isLocked: true, income: 0, expenses: 0, budgets: [])
        }

        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: Date())
        let monthStart = month?.start ?? Date.distantPast
        let monthEnd = month?.end ?? Date.distantFuture
        let monthTransactions = (try? context.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.date >= monthStart && $0.date < monthEnd })
        )) ?? []

        return YuTrackWidgetSnapshot.FinanceState(
            isLocked: false,
            income: monthTransactions.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount },
            expenses: -monthTransactions.filter { $0.amount < 0 }.reduce(0) { $0 + $1.amount },
            budgets: budgetStates(in: context, calendar: calendar)
        )
    }

    @MainActor
    private static func budgetStates(
        in context: ModelContext,
        calendar: Calendar
    ) -> [YuTrackWidgetSnapshot.FinanceBudgetState] {
        let budgets = (try? context.fetch(
            FetchDescriptor<FinanceBudget>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []
        guard !budgets.isEmpty else { return [] }

        // Nur so weit zurueck, wie der laengste laufende Abschnitt es braucht: bei lauter
        // Monatsbudgets ist das der Monatsanfang, nicht der Jahresanfang. Der Schnappschuss wird
        // bei jedem Wechsel in den Hintergrund geschrieben, das soll kein Jahr Buchungen laden.
        let periodStarts = budgets
            .compactMap(\.activePeriod)
            .compactMap { calendar.dateInterval(of: $0.calendarComponent, for: Date())?.start }
        let start = periodStarts.min() ?? calendar.dateInterval(of: .month, for: Date())?.start ?? Date.distantPast
        let expenses = ((try? context.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.date >= start && $0.amount < 0 })
        )) ?? []).map {
            FinanceBudgetCalculator.Expense(
                categoryName: $0.category,
                title: $0.title,
                tags: $0.tags,
                amount: $0.amount,
                date: $0.date
            )
        }

        return budgets
            .prefix(YuTrackWidgetSnapshotStore.maximumFinanceBudgets)
            .compactMap { budget in
                // Derselbe Zeitraum, den die Uebersicht in der App zeigt -- sonst nennt das Widget
                // eine andere Zahl als der Bildschirm, auf den es fuehrt.
                guard let period = budget.activePeriod,
                      let section = FinanceBudgetCalculator.history(
                          budget: FinanceBudgetCalculator.Budget(
                              id: budget.id,
                              name: budget.name,
                              categoryNames: budget.categoryNames,
                              titleFilters: budget.titleFilters,
                              tagFilters: budget.tagFilters,
                              limits: budget.limits,
                              sortOrder: budget.sortOrder
                          ),
                          period: period,
                          expenses: expenses,
                          sectionCount: 1
                      ).last
                else { return nil }

                return YuTrackWidgetSnapshot.FinanceBudgetState(
                    id: budget.id,
                    name: budget.name,
                    spent: section.spent,
                    limit: section.limit,
                    periodTitle: period.currentPeriodTitle
                )
            }
    }

    @MainActor
    private static func shoppingState(of list: ShoppingList) -> YuTrackWidgetSnapshot.ShoppingState {
        let items = list.activeItems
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
