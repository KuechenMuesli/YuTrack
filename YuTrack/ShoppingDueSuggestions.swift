import Foundation

nonisolated struct ShoppingPurchaseRecord: Equatable {
    let normalizedName: String
    let displayName: String
    let occurredAt: Date

    init(normalizedName: String, displayName: String, occurredAt: Date) {
        self.normalizedName = normalizedName
        self.displayName = displayName
        self.occurredAt = occurredAt
    }
}

nonisolated struct ShoppingDueSuggestion: Equatable {
    let normalizedName: String
    let displayName: String
    let score: Double
    let typicalIntervalDays: Double
    let daysSinceLast: Double
}

nonisolated enum ShoppingDueSuggestionRanker {
    static let minimumScore = 0.35
    static let sameTripWindowDays = 0.5
    static let shortestUsableIntervalDays = 1.0
    static let longestUsableIntervalDays = 120.0

    static func rank(
        records: [ShoppingPurchaseRecord],
        now: Date = Date(),
        excludedNormalizedNames: Set<String> = [],
        limit: Int = 8
    ) -> [ShoppingDueSuggestion] {
        Dictionary(grouping: records, by: \.normalizedName)
            .compactMap { normalizedName, group -> ShoppingDueSuggestion? in
                guard !excludedNormalizedNames.contains(normalizedName) else { return nil }
                return suggestion(normalizedName: normalizedName, records: group, now: now)
            }
            .filter { $0.score >= minimumScore }
            .sorted { lhs, rhs in
                lhs.score == rhs.score ? lhs.displayName < rhs.displayName : lhs.score > rhs.score
            }
            .prefix(limit)
            .map { $0 }
    }

    private static func suggestion(
        normalizedName: String,
        records: [ShoppingPurchaseRecord],
        now: Date
    ) -> ShoppingDueSuggestion? {
        let sorted = records.sorted { $0.occurredAt < $1.occurredAt }
        let occurrences = collapsedOccurrences(sorted.map(\.occurredAt))
        guard let last = occurrences.last, occurrences.count >= 2 else { return nil }

        let intervals = zip(occurrences, occurrences.dropFirst()).map { days(from: $0, to: $1) }
        guard let typical = median(intervals),
              typical >= shortestUsableIntervalDays,
              typical <= longestUsableIntervalDays else {
            return nil
        }

        let daysSinceLast = days(from: last, to: now)
        guard daysSinceLast >= 0 else { return nil }

        let spread = max(medianAbsoluteDeviation(intervals, around: typical), typical * 0.25, 1)
        let dueness = logistic((daysSinceLast - typical) / spread * 1.6)
        let countConfidence: Double
        switch intervals.count {
        case 1: countConfidence = 0.6
        case 2: countConfidence = 0.85
        default: countConfidence = 1
        }
        let regularity = min(1, typical / (spread * 2))

        let score = dueness * countConfidence * regularity * staleness(
            daysSinceLast: daysSinceLast,
            typical: typical
        )
        guard score > 0 else { return nil }

        let displayName = sorted.reversed().first { !$0.displayName.isEmpty }?.displayName ?? normalizedName

        return ShoppingDueSuggestion(
            normalizedName: normalizedName,
            displayName: displayName,
            score: score,
            typicalIntervalDays: typical,
            daysSinceLast: daysSinceLast
        )
    }

    // Zweimal am selben Tag hinzugefuegt ist ein Einkauf, kein Rhythmus -- sonst stuende in den
    // Abstaenden eine Null und der Artikel gaelte dauerhaft als faellig.
    private static func collapsedOccurrences(_ dates: [Date]) -> [Date] {
        var collapsed: [Date] = []
        for date in dates {
            if let previous = collapsed.last, days(from: previous, to: date) < sameTripWindowDays {
                continue
            }
            collapsed.append(date)
        }
        return collapsed
    }

    // Wer einen Artikel lange nicht mehr gekauft hat, kauft ihn meist gar nicht mehr. Ohne dieses
    // Abklingen stuenden ausgelaufene Gewohnheiten fuer immer ganz vorn, weil sie am
    // ueberfaelligsten sind.
    private static func staleness(daysSinceLast: Double, typical: Double) -> Double {
        let tolerated = typical * 3 + 14
        guard daysSinceLast > tolerated else { return 1 }
        return max(0, 1 - (daysSinceLast - tolerated) / tolerated)
    }

    private static func logistic(_ value: Double) -> Double {
        1 / (1 + exp(-value))
    }

    private static func days(from start: Date, to end: Date) -> Double {
        end.timeIntervalSince(start) / 86_400
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    private static func medianAbsoluteDeviation(_ values: [Double], around center: Double) -> Double {
        median(values.map { abs($0 - center) }) ?? 0
    }
}
