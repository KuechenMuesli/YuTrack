import Foundation
import SwiftData

@Model
class WeightLog {
    var id: UUID = UUID()
    var weightKilograms: Double = 0
    var date: Date = Date()
    var source: String = ""
    var healthSyncFingerprint: String?

    init(weightKilograms: Double, date: Date = Date(), source: String = "Manuell") {
        self.weightKilograms = weightKilograms
        self.date = date
        self.source = source
    }
}

enum ProfileSex: String, CaseIterable, Identifiable {
    case female = "Weiblich"
    case male = "Maennlich"
    case other = "Andere"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .female: String(localized: "Weiblich")
        case .male: String(localized: "Männlich")
        case .other: String(localized: "Andere")
        }
    }
}

enum ActivityLevel: String, CaseIterable, Identifiable {
    case sedentary
    case light
    case moderate
    case high
    case veryHigh

    var id: String { rawValue }

    var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .high: 1.725
        case .veryHigh: 1.9
        }
    }

    var title: String {
        switch self {
        case .sedentary: String(localized: "Sitzend")
        case .light: String(localized: "Leicht aktiv")
        case .moderate: String(localized: "Mäßig aktiv")
        case .high: String(localized: "Sehr aktiv")
        case .veryHigh: String(localized: "Extrem aktiv")
        }
    }

    var subtitle: String {
        switch self {
        case .sedentary: String(localized: "Bürojob, kaum Sport")
        case .light: String(localized: "1-3 Trainings pro Woche")
        case .moderate: String(localized: "3-5 Trainings pro Woche")
        case .high: String(localized: "6-7 Trainings pro Woche")
        case .veryHigh: String(localized: "Körperliche Arbeit oder zweimal täglich Training")
        }
    }

    static func closest(to factor: Double) -> ActivityLevel {
        allCases.min { abs($0.factor - factor) < abs($1.factor - factor) } ?? .light
    }
}

enum WeightGoalDirection: String {
    case lose
    case maintain
    case gain
}

// Wie schnell es gehen soll -- in **Prozent des Koerpergewichts je Woche**, nicht in Kilogramm.
// Ein Kilo je Woche ist fuer 60 kg etwas voellig anderes als fuer 110 kg; der Anteil ist die
// Groesse, auf die sich die Empfehlungen beziehen.
nonisolated enum WeeklyWeightChangeRate {
    // 0.5 % je Woche ist der etablierte Richtwert zum Abnehmen: schnell genug, um voranzukommen,
    // langsam genug, um ueberwiegend Fett und nicht Muskulatur zu verlieren. Der ueblich genannte
    // Rahmen reicht bis 1.0 %; darueber steigt der Anteil an fettfreier Masse deutlich.
    static let defaultLoss = 0.5
    // Beim Aufbau ist der sinnvolle Bereich enger: was darueber hinausgeht, ist ueberwiegend Fett.
    static let defaultGain = 0.25

    static let minimum = 0.1
    static let maximumLoss = 1.0
    static let maximumGain = 0.5

    static func `default`(for direction: WeightGoalDirection) -> Double {
        direction == .gain ? defaultGain : defaultLoss
    }

    static func maximum(for direction: WeightGoalDirection) -> Double {
        direction == .gain ? maximumGain : maximumLoss
    }

    static func clamped(_ value: Double, for direction: WeightGoalDirection) -> Double {
        min(max(value, minimum), maximum(for: direction))
    }

    // Was wirklich gilt. Null heisst "nicht gewaehlt" und faellt auf die Empfehlung der jeweiligen
    // Richtung zurueck -- so braucht es nur **einen** gespeicherten Wert, und wer nie etwas
    // eingestellt hat, bekommt beim Zunehmen nicht das Abnehm-Tempo.
    static func effective(_ stored: Double, for direction: WeightGoalDirection) -> Double {
        stored > 0 ? clamped(stored, for: direction) : `default`(for: direction)
    }

    // Was der Anteil in Kilogramm bedeutet -- die Zahl, die jemand tatsaechlich auf der Waage sieht.
    static func kilogramsPerWeek(percent: Double, bodyWeight: Double) -> Double {
        percent / 100 * bodyWeight
    }
}

struct NutritionGoalProfile {
    let targetWeightKilograms: Double
    let heightCentimeters: Double
    let ageYears: Int
    let sex: ProfileSex
    let activityFactor: Double
    let weeklyChangePercent: Double

    init(
        targetWeightKilograms: Double,
        heightCentimeters: Double,
        ageYears: Int,
        sex: ProfileSex,
        activityFactor: Double = ActivityLevel.light.factor,
        weeklyChangePercent: Double = 0
    ) {
        self.targetWeightKilograms = targetWeightKilograms
        self.heightCentimeters = heightCentimeters
        self.ageYears = ageYears
        self.sex = sex
        self.activityFactor = min(max(activityFactor, ActivityLevel.sedentary.factor), ActivityLevel.veryHigh.factor)
        self.weeklyChangePercent = weeklyChangePercent
    }

    var isComplete: Bool {
        targetWeightKilograms > 0 && heightCentimeters > 0 && ageYears > 0
    }
}

@Model
class DailyCalorieTargetLog {
    var dayKey: Int64 = 0
    var id: UUID = UUID()
    var date: Date = Date()
    var calories: Int = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(date: Date, calories: Int, calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: date)
        self.dayKey = Self.dayKey(for: day)
        self.date = day
        self.calories = calories
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> Int64 {
        Int64(calendar.startOfDay(for: date).timeIntervalSince1970)
    }

    @discardableResult
    static func upsert(
        calories: Int,
        for date: Date,
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> DailyCalorieTargetLog {
        let key = dayKey(for: date, calendar: calendar)
        let existing = ((try? context.fetch(
            FetchDescriptor<DailyCalorieTargetLog>(predicate: #Predicate { $0.dayKey == key })
        )) ?? []).sorted { $0.createdAt < $1.createdAt }

        guard let primary = existing.first else {
            let entry = DailyCalorieTargetLog(date: date, calories: calories, calendar: calendar)
            context.insert(entry)
            return entry
        }

        for duplicate in existing.dropFirst() {
            context.delete(duplicate)
        }

        if primary.calories != calories {
            primary.calories = calories
            primary.updatedAt = Date()
        }
        return primary
    }
}

struct EnergyExpenditurePoint: Identifiable, Hashable {
    let date: Date
    let calories: Double
    let averageCalories: Double?

    var id: TimeInterval {
        date.timeIntervalSinceReferenceDate
    }
}

struct NutritionTargets {
    let calories: Int
    let proteinGrams: Double
    let fatGrams: Double
    let carbohydrateGrams: Double
    let currentTrendWeight: Double?
    let weeklyWeightTrend: Double?
    let direction: WeightGoalDirection
    let explanation: String

    static let fallback = NutritionTargets(
        calories: 2000,
        proteinGrams: 120,
        fatGrams: 60,
        carbohydrateGrams: 230,
        currentTrendWeight: nil,
        weeklyWeightTrend: nil,
        direction: .maintain,
        explanation: String(localized: "Standardziel, bis Profil und Gewichtshistorie gepflegt sind.")
    )
}

final class NutritionTargetsCache {
    private var fingerprint: Int?
    private var value: NutritionTargets = .fallback

    func targets(fingerprint newFingerprint: Int, compute: () -> NutritionTargets) -> NutritionTargets {
        if fingerprint == newFingerprint {
            return value
        }

        let computed = compute()
        fingerprint = newFingerprint
        value = computed
        return computed
    }
}

struct NutritionTargetsFingerprint {
    static func make(
        profile: NutritionGoalProfile,
        weightLogs: [WeightLog],
        foodLogs: [FoodLog],
        dayStatuses: [FoodLogDayStatus],
        now: Date = Date()
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(Calendar.current.startOfDay(for: now))
        hasher.combine(profile.targetWeightKilograms)
        hasher.combine(profile.heightCentimeters)
        hasher.combine(profile.ageYears)
        hasher.combine(profile.sex)
        hasher.combine(profile.activityFactor)
        hasher.combine(profile.weeklyChangePercent)

        for log in foodLogs {
            hasher.combine(log.date)
            hasher.combine(log.calories)
        }
        for weight in weightLogs {
            hasher.combine(weight.date)
            hasher.combine(weight.weightKilograms)
        }
        for status in dayStatuses {
            hasher.combine(status.date)
            hasher.combine(status.isComplete)
        }

        return hasher.finalize()
    }
}

struct NutritionTargetCalculator {
    // Weiter zurueck schaut keine der Auswertungen. Die Einstellungen holen genau dieses Fenster,
    // statt den gesamten Bestand zu laden -- wer die Zahl hier aendert, muss sie dort mitziehen.
    static let maximumHistoryDays = 365
    static let trendWindowDays = 28
    static let trendStalenessDays = 14
    static let minimumEnergyBalanceCoverage = 0.5

    func targets(
        profile: NutritionGoalProfile,
        weightLogs: [WeightLog],
        foodLogs: [FoodLog],
        dayStatuses: [FoodLogDayStatus] = [],
        now: Date = Date()
    ) -> NutritionTargets {
        guard profile.isComplete else {
            return .fallback
        }

        let sortedWeights = weightLogs.sorted { $0.date < $1.date }
        let trend = weightTrend(from: sortedWeights, now: now)
        let currentWeight = trend.currentWeight ?? sortedWeights.last?.weightKilograms ?? profile.targetWeightKilograms
        let direction = goalDirection(currentWeight: currentWeight, targetWeight: profile.targetWeightKilograms)
        let maintenanceEstimate = basalMetabolicRate(profile: profile, currentWeight: currentWeight) * profile.activityFactor
        let calorieHistory = loggedCalorieHistory(from: foodLogs, dayStatuses: dayStatuses, now: now)
        let inferredMaintenance = inferredMaintenanceCalories(
            history: calorieHistory,
            weeklyWeightTrend: trend.weeklyChange
        )

        // **Der physiologische Schaetzwert ist der Anker, das Protokoll korrigiert ihn nur.**
        //
        // Vorher war es umgekehrt: die durchschnittlich **geloggte** Aufnahme galt als
        // Erhaltungsbedarf. Das stimmt nur, wenn wirklich jeder Tag vollstaendig erfasst ist --
        // `completeLoggedCalorieDays` haelt aber jeden Tag fuer vollstaendig, der nicht
        // ausdruecklich als unvollstaendig markiert wurde. Wer nur einen Teil seiner Mahlzeiten
        // eintraegt, bekam so einen viel zu niedrigen Erhaltungsbedarf -- und davon zog die App
        // dann noch ein Defizit ab. Das Ergebnis landete an der unteren Klammer.
        let baseCalories = plausibleMaintenance(
            inferred: inferredMaintenance,
            estimate: maintenanceEstimate
        )
        let plannedAdjustment = plannedCalorieAdjustment(
            direction: direction,
            currentWeight: currentWeight,
            weeklyChangePercent: profile.weeklyChangePercent
        )
        let trendAdjustment = trendBasedAdjustment(direction: direction, weeklyTrend: trend.weeklyChange)

        // **Nie unter den Grundumsatz.** Eine feste Untergrenze von 1300 kcal sagt nichts ueber
        // den Menschen davor -- fuer den einen ist sie unnoetig streng, fuer den anderen zu wenig
        // zum Leben. Der Grundumsatz ist die Zahl, die der Koerper in Ruhe verbraucht; darunter zu
        // planen ist keine Ernaehrung mehr.
        let basalFloor = basalMetabolicRate(profile: profile, currentWeight: currentWeight)

        // **Die eingestellte Rate ist eine Zusage, keine Untergrenze.** Der Trendzuschlag darf
        // nachsteuern -- er ist die Rueckmeldung der Waage --, aber er darf das Tempo nicht
        // beliebig ueber das setzen, was jemand gewaehlt hat. Ein Viertel Spielraum reicht, um auf
        // einen falsch geschaetzten Erhaltungsbedarf zu reagieren; darueber hinaus zaehlt die
        // Einstellung. Und ueber dem wissenschaftlich sinnvollen Hoechsttempo endet es in jedem
        // Fall.
        let adjustment = boundedAdjustment(
            planned: plannedAdjustment,
            trend: trendAdjustment,
            direction: direction,
            currentWeight: currentWeight
        )

        let targetCalories = clamp(baseCalories + adjustment, min: basalFloor, max: 5500)

        let roundedCalories = Int((targetCalories / 10).rounded() * 10)
        let macros = macroTargets(for: Double(roundedCalories))

        return NutritionTargets(
            calories: roundedCalories,
            proteinGrams: macros.proteinGrams,
            fatGrams: macros.fatGrams,
            carbohydrateGrams: macros.carbohydrateGrams,
            currentTrendWeight: trend.currentWeight,
            weeklyWeightTrend: trend.weeklyChange,
            direction: direction,
            explanation: explanation(
                direction: direction,
                trend: trend.weeklyChange,
                calorieHistory: calorieHistory,
                inferredMaintenance: inferredMaintenance
            )
        )
    }

    func energyExpenditureHistory(
        weightLogs: [WeightLog],
        foodLogs: [FoodLog],
        dayStatuses: [FoodLogDayStatus] = [],
        now: Date = Date()
    ) -> [EnergyExpenditurePoint] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let calorieDays = completeLoggedCalorieDays(from: foodLogs, dayStatuses: dayStatuses, now: now, historyDays: Self.maximumHistoryDays)
            .filter { $0.date < today }
        let trendWeightPoints = trendWeightPoints(from: weightLogs, now: now, historyDays: Self.maximumHistoryDays)
            .filter { $0.date < today }
        guard calorieDays.count >= 2, trendWeightPoints.count >= 2 else { return [] }

        let trendWeightsByDay = Dictionary(uniqueKeysWithValues: trendWeightPoints.map { ($0.date, $0.weightKilograms) })
        let rawPoints = calorieDays.compactMap { day -> EnergyExpenditurePoint? in
            guard let trendWeight = trendWeightsByDay[day.date],
                  let previousDay = calendar.date(byAdding: .day, value: -1, to: day.date),
                  let previousTrendWeight = trendWeightsByDay[calendar.startOfDay(for: previousDay)] else {
                return nil
            }

            let dailyTrendChange = trendWeight - previousTrendWeight
            let estimatedBurn = day.calories - dailyTrendChange * 7700
            guard estimatedBurn.isFinite else { return nil }

            return EnergyExpenditurePoint(
                date: day.date,
                calories: clamp(estimatedBurn, min: 900, max: 6000),
                averageCalories: nil
            )
        }
        .sorted { $0.date < $1.date }

        return rawPoints
    }

    private func macroTargets(for calories: Double) -> (proteinGrams: Double, fatGrams: Double, carbohydrateGrams: Double) {
        let protein = (calories * 0.26 / 4).roundedForTarget
        let fat = (calories * 0.24 / 9).roundedForTarget
        let carbs = ((calories - protein * 4 - fat * 9) / 4).roundedForTarget
        return (protein, fat, max(carbs, 0))
    }

    private func basalMetabolicRate(profile: NutritionGoalProfile, currentWeight: Double) -> Double {
        let sexOffset: Double
        switch profile.sex {
        case .female:
            sexOffset = -161
        case .male:
            sexOffset = 5
        case .other:
            sexOffset = -78
        }

        return 10 * currentWeight + 6.25 * profile.heightCentimeters - 5 * Double(profile.ageYears) + sexOffset
    }

    private func goalDirection(currentWeight: Double, targetWeight: Double) -> WeightGoalDirection {
        Self.goalDirection(currentWeight: currentWeight, targetWeight: targetWeight)
    }

    static func goalDirection(currentWeight: Double, targetWeight: Double) -> WeightGoalDirection {
        let delta = targetWeight - currentWeight
        if delta > 0.5 { return .gain }
        if delta < -0.5 { return .lose }
        return .maintain
    }

    // Das Tempo kommt jetzt aus der Einstellung und nicht mehr aus dem **Abstand** zum Ziel.
    // Vorher galt: je naeher das Ziel, desto langsamer -- das klingt vernuenftig, hat aber mit der
    // Sache nichts zu tun. Wie schnell jemand abnehmen kann, ohne Muskulatur zu verlieren, haengt
    // an seinem Koerpergewicht, nicht daran, wie weit er noch vom Ziel entfernt ist.
    //
    // Ein Kilogramm Koerpermasse entspricht rund 7700 kcal -- der ueblich verwendete Wert.
    private func plannedCalorieAdjustment(
        direction: WeightGoalDirection,
        currentWeight: Double,
        weeklyChangePercent: Double
    ) -> Double {
        guard direction != .maintain else { return 0 }

        let percent = WeeklyWeightChangeRate.effective(weeklyChangePercent, for: direction)
        let kilogramsPerWeek = WeeklyWeightChangeRate.kilogramsPerWeek(percent: percent, bodyWeight: currentWeight)
        let caloriesPerDay = kilogramsPerWeek * 7700 / 7

        return direction == .lose ? -caloriesPerDay : caloriesPerDay
    }

    // Was das Protokoll ueber den Erhaltungsbedarf sagt, wird **begrenzt** uebernommen: es beruht
    // darauf, dass wirklich alles erfasst wurde, und das laesst sich nicht pruefen. Weicht es mehr
    // als ein Viertel vom physiologischen Schaetzwert ab, ist eher das Protokoll unvollstaendig
    // als der Mensch aussergewoehnlich -- Mifflin-St Jeor liegt fuer die allermeisten innerhalb
    // von rund 10 Prozent.
    private func boundedAdjustment(
        planned: Double,
        trend: Double,
        direction: WeightGoalDirection,
        currentWeight: Double
    ) -> Double {
        guard direction != .maintain else { return planned + trend }

        let ceilingKilograms = WeeklyWeightChangeRate.kilogramsPerWeek(
            percent: WeeklyWeightChangeRate.maximum(for: direction),
            bodyWeight: currentWeight
        )
        let ceiling = ceilingKilograms * 7700 / 7
        let limit = min(abs(planned) * 1.25, ceiling)

        return min(max(planned + trend, -limit), limit)
    }

    private func plausibleMaintenance(inferred: Double?, estimate: Double) -> Double {
        guard let inferred else { return estimate }
        return clamp(inferred, min: estimate * 0.75, max: estimate * 1.25)
    }

    private func trendBasedAdjustment(direction: WeightGoalDirection, weeklyTrend: Double?) -> Double {
        guard let weeklyTrend else { return 0 }
        let tolerance = 0.1

        switch direction {
        case .gain:
            return weeklyTrend <= tolerance ? 150 : 0
        case .lose:
            return weeklyTrend >= -tolerance ? -150 : 0
        case .maintain:
            if weeklyTrend > tolerance { return -100 }
            if weeklyTrend < -tolerance { return 100 }
            return 0
        }
    }

    private func completeLoggedCalorieDays(
        from foodLogs: [FoodLog],
        dayStatuses: [FoodLogDayStatus],
        now: Date,
        historyDays: Int
    ) -> [LoggedCalorieDay] {
        let calendar = Calendar.current
        let incompleteDays = Set(
            dayStatuses
                .filter { !$0.isComplete }
                .map { calendar.startOfDay(for: $0.date) }
        )
        let start = calendar.date(byAdding: .day, value: -historyDays, to: now) ?? now
        let recentLogs = foodLogs.filter { $0.date >= start && $0.date <= now }
        let grouped = Dictionary(grouping: recentLogs) { calendar.startOfDay(for: $0.date) }

        return grouped.compactMap { day, logs -> LoggedCalorieDay? in
            guard !incompleteDays.contains(day) else { return nil }
            let calories = logs.reduce(0) { $0 + $1.calories }
            guard calories > 0 else { return nil }
            return LoggedCalorieDay(date: day, calories: Double(calories))
        }
        .sorted { $0.date < $1.date }
    }

    private func trendWeightPoints(from weights: [WeightLog], now: Date, historyDays: Int) -> [TrendWeightPoint] {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -historyDays, to: now) ?? now
        let dailyWeights = Dictionary(grouping: weights.filter { $0.date >= start && $0.date <= now }) { log in
            calendar.startOfDay(for: log.date)
        }
        .compactMapValues { logs in
            logs.max { $0.date < $1.date }?.weightKilograms
        }
        .sorted { $0.key < $1.key }

        guard let firstDate = dailyWeights.first?.key,
              let lastDate = dailyWeights.last?.key,
              let firstWeight = dailyWeights.first?.value else {
            return []
        }

        let alpha = 0.1
        var currentTrend = firstWeight
        var points: [TrendWeightPoint] = []
        let daysCount = calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 0

        for dayOffset in 0...daysCount {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: firstDate) else { continue }
            if let measuredWeight = dailyWeights.first(where: { calendar.isDate($0.key, inSameDayAs: date) })?.value {
                currentTrend = currentTrend + alpha * (measuredWeight - currentTrend)
            }
            points.append(TrendWeightPoint(date: date, weightKilograms: currentTrend))
        }

        return points
    }

    private func loggedCalorieHistory(from foodLogs: [FoodLog], dayStatuses: [FoodLogDayStatus], now: Date) -> LoggedCalorieHistory {
        let calendar = Calendar.current
        let dailyTotals = completeLoggedCalorieDays(from: foodLogs, dayStatuses: dayStatuses, now: now, historyDays: 120)

        let windows: [(days: Int, minimumDays: Int, weight: Double)] = [
            (14, 3, 0.5),
            (42, 7, 0.3),
            (120, 14, 0.2)
        ]

        var weightedAverage = 0.0
        var totalWeight = 0.0
        var usedWindowDescriptions: [String] = []

        for window in windows {
            let windowStart = calendar.date(byAdding: .day, value: -window.days, to: now) ?? now
            let days = dailyTotals.filter { $0.date >= windowStart }
            guard days.count >= window.minimumDays else { continue }

            let average = days.reduce(0) { $0 + $1.calories } / Double(days.count)
            weightedAverage += average * window.weight
            totalWeight += window.weight
            usedWindowDescriptions.append(String(localized: "\(window.days) Tage"))
        }

        let average = totalWeight > 0 ? weightedAverage / totalWeight : nil

        let balanceStart = calendar.date(
            byAdding: .day,
            value: -Self.trendWindowDays,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let balanceDays = dailyTotals.filter { $0.date >= balanceStart }
        let balanceAverage = balanceDays.isEmpty
            ? nil
            : balanceDays.reduce(0) { $0 + $1.calories } / Double(balanceDays.count)

        return LoggedCalorieHistory(
            averageCalories: average,
            loggedDayCount: dailyTotals.count,
            usedWindowDescriptions: usedWindowDescriptions,
            balanceWindowAverage: balanceAverage,
            balanceWindowCoverage: Double(balanceDays.count) / Double(Self.trendWindowDays)
        )
    }

    // Die Bilanzgleichung gilt nur, wenn die gegessenen Kalorien denselben Zeitraum abdecken wie
    // die Gewichtsaenderung. Fehlen Tage, wuerde eine Zunahme waehrend einer Log-Luecke als
    // gesunkener Bedarf gedeutet - und das Ziel faellt immer weiter.
    private func inferredMaintenanceCalories(history: LoggedCalorieHistory, weeklyWeightTrend: Double?) -> Double? {
        guard let weeklyWeightTrend,
              let windowAverage = history.balanceWindowAverage,
              history.balanceWindowCoverage >= Self.minimumEnergyBalanceCoverage else { return nil }

        let dailyEnergyBalance = weeklyWeightTrend * 7700 / 7
        return windowAverage - dailyEnergyBalance
    }

    private func weightTrend(from weights: [WeightLog], now: Date) -> (currentWeight: Double?, weeklyChange: Double?) {
        guard !weights.isEmpty else { return (nil, nil) }
        
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -60, to: now) ?? now
        let recent = weights.filter { $0.date >= start && $0.date <= now }
        guard !recent.isEmpty else { return (weights.last?.weightKilograms, nil) }

        // Group by day to get one value per day
        let dailyWeights = Dictionary(grouping: recent) { calendar.startOfDay(for: $0.date) }
            .compactMapValues { logs in logs.last?.weightKilograms }
            .sorted { $0.key < $1.key }
        
        guard let firstDate = dailyWeights.first?.key else { return (nil, nil) }
        
        // EWMA Trend Calculation
        // Factor 0.1 is standard for weight tracking (e.g. Hacker's Diet)
        let alpha = 0.1
        var currentTrend = dailyWeights.first!.value

        let daysCount = calendar.dateComponents([.day], from: firstDate, to: now).day ?? 0

        for i in 0...daysCount {
            if let date = calendar.date(byAdding: .day, value: i, to: firstDate),
               let dailyWeight = dailyWeights.first(where: { calendar.isDate($0.key, inSameDayAs: date) })?.value {
                currentTrend = currentTrend + alpha * (dailyWeight - currentTrend)
            }
        }

        return (currentTrend, weeklyChange(from: dailyWeights, now: now))
    }

    // Die Steigung kommt aus einer Ausgleichsgeraden ueber die Messungen selbst. Vorher war es die
    // Differenz zweier aufeinanderfolgender EWMA-Schritte mal sieben - das misst die Aenderung pro
    // *Messung*, nicht pro Tag, und meldete bei seltenerem Wiegen ein Vielfaches desselben Verlaufs.
    private func weeklyChange(from dailyWeights: [(key: Date, value: Double)], now: Date) -> Double? {
        let calendar = Calendar.current
        let windowStart = calendar.date(
            byAdding: .day,
            value: -Self.trendWindowDays,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let window = dailyWeights.filter { $0.key >= windowStart }

        guard window.count >= 3, let lastDate = window.last?.key else { return nil }

        // Ein Trend aus alten Messungen beschreibt nicht die Gegenwart.
        let daysSinceLastEntry = calendar.dateComponents([.day], from: lastDate, to: now).day ?? 0
        guard daysSinceLastEntry <= Self.trendStalenessDays else { return nil }

        let spannedDays = calendar.dateComponents([.day], from: window[0].key, to: lastDate).day ?? 0
        guard spannedDays >= 7 else { return nil }

        let points = window.map { entry -> (x: Double, y: Double) in
            let day = calendar.dateComponents([.day], from: window[0].key, to: entry.key).day ?? 0
            return (Double(day), entry.value)
        }

        let count = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / count
        let meanY = points.reduce(0) { $0 + $1.y } / count
        let variance = points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        guard variance > 0 else { return nil }

        let covariance = points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) }
        return covariance / variance * 7
    }

    private func explanation(
        direction: WeightGoalDirection,
        trend: Double?,
        calorieHistory: LoggedCalorieHistory,
        inferredMaintenance: Double?
    ) -> String {
        let base: String
        if let inferredMaintenance {
            let windows = calorieHistory.usedWindowDescriptions.joined(separator: ", ")
            base = String(localized: "Geschätzter Verbrauch: \(Int(inferredMaintenance.rounded())) kcal aus vollständigen Logging-Tagen (\(windows)) und Gewichtsverlauf.")
        } else if calorieHistory.averageCalories != nil {
            let windows = calorieHistory.usedWindowDescriptions.joined(separator: ", ")
            base = String(localized: "Berechnet aus vollständigen Logging-Tagen (\(windows)); 0-kcal- und unvollständige Tage werden ignoriert.")
        } else {
            base = String(localized: "Berechnet aus Profil-Grundumsatz; noch zu wenige vollständige Logging-Tage und Gewichtsdaten.")
        }

        guard let trend else { return base }

        switch direction {
        case .gain where trend <= 0.1:
            return String(localized: "\(base) Trend steigt nicht, daher +150 kcal.")
        case .lose where trend >= -0.1:
            return String(localized: "\(base) Trend faellt nicht, daher -150 kcal.")
        case .maintain where abs(trend) > 0.1:
            return String(localized: "\(base) Trend weicht vom Halten ab, Ziel wurde korrigiert.")
        default:
            return base
        }
    }

    private func clamp(_ value: Double, min minimum: Double, max maximum: Double) -> Double {
        Swift.max(minimum, Swift.min(maximum, value))
    }
}

private struct LoggedCalorieHistory {
    let averageCalories: Double?
    let loggedDayCount: Int
    let usedWindowDescriptions: [String]
    // Nur diese Tage liegen im selben Zeitraum wie der Gewichtstrend und taugen fuer die
    // Energiebilanz; `averageCalories` mittelt bis zu 120 Tage und passt nicht dazu.
    let balanceWindowAverage: Double?
    let balanceWindowCoverage: Double
}

private struct LoggedCalorieDay {
    let date: Date
    let calories: Double
}

private struct TrendWeightPoint {
    let date: Date
    let weightKilograms: Double
}

private extension Double {
    var roundedForTarget: Double {
        (self * 10).rounded() / 10
    }
}
