import Foundation
import SwiftData

@Model
class WeightLog {
    var id: UUID = UUID()
    var weightKilograms: Double
    var date: Date
    var source: String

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
}

enum WeightGoalDirection: String {
    case lose
    case maintain
    case gain
}

struct NutritionGoalProfile {
    let targetWeightKilograms: Double
    let heightCentimeters: Double
    let ageYears: Int
    let sex: ProfileSex
    let activityFactor: Double

    var isComplete: Bool {
        targetWeightKilograms > 0 && heightCentimeters > 0 && ageYears > 0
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
        explanation: "Standardziel, bis Profil und Gewichtshistorie gepflegt sind."
    )
}

struct NutritionTargetCalculator {
    func targets(profile: NutritionGoalProfile, weightLogs: [WeightLog], foodLogs: [FoodLog], now: Date = Date()) -> NutritionTargets {
        guard profile.isComplete else {
            return .fallback
        }

        let sortedWeights = weightLogs.sorted { $0.date < $1.date }
        let trend = weightTrend(from: sortedWeights, now: now)
        let currentWeight = trend.currentWeight ?? sortedWeights.last?.weightKilograms ?? profile.targetWeightKilograms
        let direction = goalDirection(currentWeight: currentWeight, targetWeight: profile.targetWeightKilograms)
        let bmr = basalMetabolicRate(profile: profile, currentWeight: currentWeight)
        let estimatedMaintenance = bmr * profile.activityFactor
        let averageCalories = recentAverageCalories(from: foodLogs, now: now)

        let baseCalories = averageCalories ?? estimatedMaintenance
        let plannedAdjustment = plannedCalorieAdjustment(direction: direction, currentWeight: currentWeight, targetWeight: profile.targetWeightKilograms)
        let trendAdjustment = trendBasedAdjustment(direction: direction, weeklyTrend: trend.weeklyChange)
        let targetCalories = clamp(baseCalories + plannedAdjustment + trendAdjustment, min: 1300, max: 4500)

        let protein = max(1.6 * currentWeight, 90)
        let fat = max((targetCalories * 0.25) / 9, 40)
        let carbs = max((targetCalories - protein * 4 - fat * 9) / 4, 80)

        return NutritionTargets(
            calories: Int((targetCalories / 10).rounded() * 10),
            proteinGrams: protein.roundedForTarget,
            fatGrams: fat.roundedForTarget,
            carbohydrateGrams: carbs.roundedForTarget,
            currentTrendWeight: trend.currentWeight,
            weeklyWeightTrend: trend.weeklyChange,
            direction: direction,
            explanation: explanation(direction: direction, trend: trend.weeklyChange, averageCalories: averageCalories)
        )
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
        let delta = targetWeight - currentWeight
        if delta > 0.5 { return .gain }
        if delta < -0.5 { return .lose }
        return .maintain
    }

    private func plannedCalorieAdjustment(direction: WeightGoalDirection, currentWeight: Double, targetWeight: Double) -> Double {
        let distance = abs(targetWeight - currentWeight)
        let cappedWeeklyChange = min(max(distance / 16, 0.15), 0.5)
        let caloriesPerDay = cappedWeeklyChange * 7700 / 7

        switch direction {
        case .lose:
            return -caloriesPerDay
        case .gain:
            return caloriesPerDay
        case .maintain:
            return 0
        }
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

    private func recentAverageCalories(from foodLogs: [FoodLog], now: Date) -> Double? {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -14, to: now) ?? now
        let recentLogs = foodLogs.filter { $0.date >= start && $0.date <= now }
        let grouped = Dictionary(grouping: recentLogs) { calendar.startOfDay(for: $0.date) }
        let dailyTotals = grouped.values.map { logs in logs.reduce(0) { $0 + $1.calories } }.filter { $0 > 0 }
        guard dailyTotals.count >= 3 else { return nil }
        return Double(dailyTotals.reduce(0, +)) / Double(dailyTotals.count)
    }

    private func weightTrend(from weights: [WeightLog], now: Date) -> (currentWeight: Double?, weeklyChange: Double?) {
        guard let latest = weights.last else { return (nil, nil) }
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -28, to: now) ?? now
        let recent = weights.filter { $0.date >= start && $0.date <= now }
        guard recent.count >= 2 else { return (latest.weightKilograms, nil) }

        let origin = recent[0].date.timeIntervalSinceReferenceDate
        let points = recent.map { log in
            ((log.date.timeIntervalSinceReferenceDate - origin) / 86_400, log.weightKilograms)
        }
        let meanX = points.reduce(0) { $0 + $1.0 } / Double(points.count)
        let meanY = points.reduce(0) { $0 + $1.1 } / Double(points.count)
        let numerator = points.reduce(0) { $0 + (($1.0 - meanX) * ($1.1 - meanY)) }
        let denominator = points.reduce(0) { $0 + pow($1.0 - meanX, 2) }
        guard denominator > 0 else { return (latest.weightKilograms, nil) }

        let dailySlope = numerator / denominator
        let latestX = (latest.date.timeIntervalSinceReferenceDate - origin) / 86_400
        let trendWeight = meanY + dailySlope * (latestX - meanX)
        return (trendWeight, dailySlope * 7)
    }

    private func explanation(direction: WeightGoalDirection, trend: Double?, averageCalories: Double?) -> String {
        let base = averageCalories == nil ? "Berechnet aus Profil und Aktivitaet." : "Berechnet aus deinem Tracking der letzten 14 Tage."
        guard let trend else { return base }

        switch direction {
        case .gain where trend <= 0.1:
            return "\(base) Trend steigt nicht, daher +150 kcal."
        case .lose where trend >= -0.1:
            return "\(base) Trend faellt nicht, daher -150 kcal."
        case .maintain where abs(trend) > 0.1:
            return "\(base) Trend weicht vom Halten ab, Ziel wurde korrigiert."
        default:
            return base
        }
    }

    private func clamp(_ value: Double, min minimum: Double, max maximum: Double) -> Double {
        Swift.max(minimum, Swift.min(maximum, value))
    }
}

private extension Double {
    var roundedForTarget: Double {
        (self * 10).rounded() / 10
    }
}
