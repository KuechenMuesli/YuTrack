import Foundation
import SwiftData

@MainActor
enum HealthDataSync {
    static let source = "Health"

    static func mergeWeightSamples(
        _ samples: [ImportedHealthWeightSample],
        into modelContext: ModelContext,
        existingLogs: [WeightLog]
    ) -> Int {
        var changedCount = 0
        var healthLogsByDate: [Int64: WeightLog] = [:]
        for log in existingLogs where log.source == source {
            healthLogsByDate[dateKey(for: log.date)] = log
        }

        for sample in samples where sample.weightKilograms > 0 {
            let key = dateKey(for: sample.date)
            if let existingLog = healthLogsByDate[key] {
                if existingLog.weightKilograms != sample.weightKilograms || existingLog.date != sample.date {
                    existingLog.weightKilograms = sample.weightKilograms
                    existingLog.date = sample.date
                    changedCount += 1
                }
            } else {
                let log = WeightLog(
                    weightKilograms: sample.weightKilograms,
                    date: sample.date,
                    source: source
                )
                modelContext.insert(log)
                healthLogsByDate[key] = log
                changedCount += 1
            }
        }

        if changedCount > 0 {
            try? modelContext.save()
        }

        return changedCount
    }

    private static func dateKey(for date: Date) -> Int64 {
        Int64((date.timeIntervalSinceReferenceDate * 1000).rounded())
    }
}
