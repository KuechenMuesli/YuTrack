import Foundation

// Die Saldo-Prognose. Sie zerlegt die Zukunft in drei Teile, weil sie verschieden sicher sind:
//
//   1. **Feste Termine** aus den wiederkehrenden Buchungen -- Betrag und Datum stehen fest, hier
//      wird nichts geschaetzt.
//   2. **Regelmaessiges ohne Vorlage** -- gleiche Bezeichnung, verlaesslicher Rhythmus, aber nie
//      als Vorlage erfasst (Erkennung wie in `FinanceRecurrenceDetector`). Betrag und Abstand
//      kommen aus dem Median der Historie, nicht aus dem Mittel: ein einzelner Ausreisser soll den
//      Rhythmus nicht verschieben.
//   3. **Der Rest** -- das taegliche Auf und Ab. Nur dieser Teil ist zufaellig, und nur er erzeugt
//      die Spanne.
//
// Fuer den dritten Teil wird **gebootstrappt statt eine Normalverteilung unterstellt**: die
// taeglichen Salden sind stark schief (viele Nullen, wenige grosse Ausgaben), und eine
// Normalverteilung ueber 30 Tage passt darauf schlecht. Gezogen wird in **Bloecken von sieben
// Tagen**, damit der Wochenrhythmus erhalten bleibt -- wer samstags einkauft, tut das auch im
// naechsten Monat samstags.
//
// Der Zufall ist **gesaet**: dieselbe Historie ergibt dieselbe Prognose. Eine Kurve, die bei jedem
// Hinschauen anders aussieht, ist keine Aussage, sondern ein Flackern.
nonisolated enum FinanceForecast {
    // Wie viele Tage Historie mindestens noetig sind, damit die Spanne etwas aussagt. Darunter
    // wird nichts gezeigt: eine Prognose aus drei Tagen ist geraten, und genau das war die
    // Ansage.
    static let minimumHistoryDays = 28
    static let lookbackDays = 365
    static let blockLength = 7
    static let pathCount = 800

    struct Booking: Equatable, Sendable {
        let dayIndex: Int
        let amount: Double
        let normalizedTitle: String
        let hasTemplate: Bool

        init(dayIndex: Int, amount: Double, normalizedTitle: String, hasTemplate: Bool) {
            self.dayIndex = dayIndex
            self.amount = amount
            self.normalizedTitle = normalizedTitle
            self.hasTemplate = hasTemplate
        }
    }

    // Ein fester Termin aus einer Vorlage. Die Termine rechnet der Aufrufer aus, weil dort schon
    // `RecurringTransactionService` steht -- zwei Fassungen derselben Intervall-Arithmetik waeren
    // zwei, die auseinanderlaufen koennen.
    struct ScheduledPayment: Equatable, Sendable {
        let dayIndex: Int
        let amount: Double

        init(dayIndex: Int, amount: Double) {
            self.dayIndex = dayIndex
            self.amount = amount
        }
    }

    struct Point: Equatable, Sendable {
        let dayIndex: Int
        let expected: Double
        let lower: Double
        let upper: Double
    }

    struct Result: Equatable, Sendable {
        let points: [Point]
        let startingBalance: Double
        // Woraus sich die Prognose speist. Die Oberflaeche soll sagen koennen, *warum* sie das
        // glaubt -- eine Zahl ohne Herkunft ist genau das "koennte so ungefaehr passen", das hier
        // vermieden werden soll.
        let scheduledTotal: Double
        let regularTotal: Double
        let variableDailyMean: Double
        let historyDays: Int

        var isEmpty: Bool { points.isEmpty }
        var endingExpected: Double { points.last?.expected ?? startingBalance }
        var endingLower: Double { points.last?.lower ?? startingBalance }
        var endingUpper: Double { points.last?.upper ?? startingBalance }
    }

    static func make(
        startingBalance: Double,
        history: [Booking],
        scheduled: [ScheduledPayment],
        today: Int,
        horizonDays: Int,
        resolution: Int = 1
    ) -> Result {
        guard horizonDays > 0 else {
            return Result(points: [], startingBalance: startingBalance, scheduledTotal: 0,
                          regularTotal: 0, variableDailyMean: 0, historyDays: 0)
        }

        let windowStart = today - lookbackDays
        let recent = history.filter { $0.dayIndex > windowStart && $0.dayIndex <= today }
        let historyDays = span(of: recent, today: today)

        let regularTitles = FinanceRecurrenceDetector.regularTitles(
            from: recent
                .filter { !$0.hasTemplate }
                .map { FinanceRecurrenceSample(normalizedTitle: $0.normalizedTitle, dayIndex: $0.dayIndex) }
        )

        let projectedRegular = projectRegular(
            from: recent.filter { !$0.hasTemplate && regularTitles.contains($0.normalizedTitle) },
            today: today,
            horizonDays: horizonDays
        )

        // Was fest oder regelmaessig ist, darf im Zufallsteil nicht noch einmal auftauchen --
        // sonst zaehlt die Miete zweimal.
        let variable = recent.filter { !$0.hasTemplate && !regularTitles.contains($0.normalizedTitle) }
        let dailyNets = dailySeries(of: variable, from: windowStart + 1, to: today)

        var fixedByDay = [Double](repeating: 0, count: horizonDays + 1)
        for payment in scheduled where payment.dayIndex > today && payment.dayIndex <= today + horizonDays {
            fixedByDay[payment.dayIndex - today] += payment.amount
        }
        for payment in projectedRegular {
            fixedByDay[payment.dayIndex - today] += payment.amount
        }

        let scheduledTotal = scheduled
            .filter { $0.dayIndex > today && $0.dayIndex <= today + horizonDays }
            .reduce(0) { $0 + $1.amount }
        let regularTotal = projectedRegular.reduce(0) { $0 + $1.amount }
        let dailyMean = dailyNets.isEmpty ? 0 : dailyNets.reduce(0, +) / Double(dailyNets.count)

        guard historyDays >= minimumHistoryDays, !dailyNets.isEmpty else {
            return Result(points: [], startingBalance: startingBalance, scheduledTotal: scheduledTotal,
                          regularTotal: regularTotal, variableDailyMean: dailyMean, historyDays: historyDays)
        }

        let points = simulate(
            startingBalance: startingBalance,
            fixedByDay: fixedByDay,
            dailyNets: dailyNets,
            today: today,
            horizonDays: horizonDays,
            resolution: max(1, resolution)
        )

        return Result(points: points, startingBalance: startingBalance, scheduledTotal: scheduledTotal,
                      regularTotal: regularTotal, variableDailyMean: dailyMean, historyDays: historyDays)
    }

    // MARK: - Der zufaellige Teil

    private static func simulate(
        startingBalance: Double,
        fixedByDay: [Double],
        dailyNets: [Double],
        today: Int,
        horizonDays: Int,
        resolution: Int
    ) -> [Point] {
        var generator = SeededGenerator(seed: 0x59_75_54_72_61_63_6B_00)
        var running = [Double](repeating: startingBalance, count: pathCount)
        // Je Pfad die Position im laufenden Block: so bleiben sieben aufeinanderfolgende Tage
        // zusammen, statt jeden Tag neu zu wuerfeln.
        var cursor = [Int](repeating: 0, count: pathCount)
        var remainingInBlock = [Int](repeating: 0, count: pathCount)

        var points: [Point] = []
        points.reserveCapacity(horizonDays / resolution + 1)

        for offset in 1...horizonDays {
            for path in 0..<pathCount {
                if remainingInBlock[path] == 0 {
                    cursor[path] = Int(generator.next(upperBound: UInt64(dailyNets.count)))
                    remainingInBlock[path] = blockLength
                }
                running[path] += dailyNets[cursor[path] % dailyNets.count]
                cursor[path] += 1
                remainingInBlock[path] -= 1
            }

            for path in 0..<pathCount {
                running[path] += fixedByDay[offset]
            }

            guard offset % resolution == 0 || offset == horizonDays else { continue }

            let sorted = running.sorted()
            points.append(
                Point(
                    dayIndex: today + offset,
                    expected: quantile(sorted, 0.5),
                    lower: quantile(sorted, 0.1),
                    upper: quantile(sorted, 0.9)
                )
            )
        }

        return points
    }

    // MARK: - Regelmaessiges ohne Vorlage

    private static func projectRegular(
        from bookings: [Booking],
        today: Int,
        horizonDays: Int
    ) -> [ScheduledPayment] {
        var byTitle: [String: [Booking]] = [:]
        for booking in bookings {
            byTitle[booking.normalizedTitle, default: []].append(booking)
        }

        var payments: [ScheduledPayment] = []
        for (_, group) in byTitle.sorted(by: { $0.key < $1.key }) {
            let days = Set(group.map(\.dayIndex)).sorted()
            guard days.count >= 2, let last = days.last else { continue }

            let intervals = zip(days, days.dropFirst()).map { Double($1 - $0) }
            let interval = Int(median(intervals).rounded())
            guard interval > 0 else { continue }

            // Der Median des Betrags je Termin, nicht die Summe: an einem Tag koennen mehrere
            // Buchungen desselben Titels stehen, und der typische Termin ist ihre Summe.
            var amountsByDay: [Int: Double] = [:]
            for booking in group {
                amountsByDay[booking.dayIndex, default: 0] += booking.amount
            }
            let amount = median(Array(amountsByDay.values))
            guard amount != 0 else { continue }

            var next = last + interval
            while next <= today + horizonDays {
                if next > today {
                    payments.append(ScheduledPayment(dayIndex: next, amount: amount))
                }
                next += interval
            }
        }
        return payments.sorted { $0.dayIndex < $1.dayIndex }
    }

    // MARK: - Hilfen

    // **Tage ohne Buchung zaehlen mit.** Ohne die Nullen waere der Mittelwert der eines
    // Einkaufstages und nicht der eines Tages -- die Prognose liefe um ein Vielfaches zu steil.
    private static func dailySeries(of bookings: [Booking], from start: Int, to end: Int) -> [Double] {
        guard end >= start else { return [] }
        var series = [Double](repeating: 0, count: end - start + 1)
        for booking in bookings where booking.dayIndex >= start && booking.dayIndex <= end {
            series[booking.dayIndex - start] += booking.amount
        }
        return series
    }

    private static func span(of bookings: [Booking], today: Int) -> Int {
        guard let first = bookings.map(\.dayIndex).min() else { return 0 }
        return max(0, today - first + 1)
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }

    private static func quantile(_ sorted: [Double], _ probability: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        guard sorted.count > 1 else { return sorted[0] }
        let position = probability * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }
}

// Ein eigener Generator statt `SystemRandomNumberGenerator`: die Prognose muss bei gleicher
// Historie gleich ausfallen. xoshiro-artig, gesaet ueber SplitMix64.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
