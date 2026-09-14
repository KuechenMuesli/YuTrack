import Foundation

// Die Rechnung hinter einer Gruppe -- rein und per `swift` pruefbar. Gerechnet wird in Cent, damit
// "10 durch 3" nicht in drei Buchungen ueber 3,33 endet, die zusammen 9,99 ergeben.
nonisolated enum FinanceGroupLedger {
    struct Entry: Equatable {
        let kind: FinanceGroupTransactionKind
        let amount: Double
        let potAmount: Double
    }

    static func cents(_ amount: Double) -> Int {
        Int((amount * 100).rounded())
    }

    static func amount(cents: Int) -> Double {
        Double(cents) / 100
    }

    // Was von einer Ausgabe noch niemand traegt: der Betrag ohne den Teil aus der Kasse und ohne
    // die Anteile. Nie negativ -- wer mehr eintraegt, als die Ausgabe gross ist, hat sich
    // vertan, und das faengt die Eingabe ab.
    static func openAmount(amount: Double, potAmount: Double, shares: [Double]) -> Double {
        let open = cents(amount) - cents(potAmount) - shares.map(cents).reduce(0, +)
        return self.amount(cents: max(0, open))
    }

    // Ob Kasse und Anteile in die Ausgabe passen.
    static func fits(amount: Double, potAmount: Double, shares: [Double]) -> Bool {
        cents(potAmount) + shares.map(cents).reduce(0, +) <= cents(amount)
            && cents(potAmount) >= 0 && shares.allSatisfy { cents($0) >= 0 }
    }

    // Der Stand der Kasse: Einnahmen hinein, der Kassenanteil der Ausgaben heraus.
    static func potBalance(_ entries: [Entry]) -> Double {
        let total = entries.reduce(0) { sum, entry in
            switch entry.kind {
            case .income: sum + cents(entry.amount)
            case .expense: sum - cents(entry.potAmount)
            }
        }
        return amount(cents: total)
    }

    struct ShareEntry: Equatable {
        let userID: UUID
        let kind: FinanceGroupTransactionKind
        let amount: Double
        let date: Date
    }

    // Was jemand in einem Zeitraum getragen hat: `paid` sind Anteile an Ausgaben, `contributed`
    // Anteile an Einnahmen (Einzahlungen in die Kasse). Beides zusammen ist das, was die Person
    // aus eigener Tasche gegeben hat.
    struct Contribution: Equatable {
        let userID: UUID
        let paid: Double
        let contributed: Double

        var total: Double { FinanceGroupLedger.amount(cents: FinanceGroupLedger.cents(paid) + FinanceGroupLedger.cents(contributed)) }
    }

    static func contributions(_ shares: [ShareEntry], in interval: DateInterval?) -> [Contribution] {
        var paid: [UUID: Int] = [:]
        var contributed: [UUID: Int] = [:]
        for share in shares {
            if let interval, !interval.contains(share.date) { continue }
            switch share.kind {
            case .expense: paid[share.userID, default: 0] += cents(share.amount)
            case .income: contributed[share.userID, default: 0] += cents(share.amount)
            }
        }
        let users = Set(paid.keys).union(contributed.keys)
        return users
            .map { Contribution(userID: $0, paid: amount(cents: paid[$0] ?? 0), contributed: amount(cents: contributed[$0] ?? 0)) }
            .sorted { lhs, rhs in
                if lhs.total != rhs.total { return lhs.total > rhs.total }
                return lhs.userID.uuidString < rhs.userID.uuidString
            }
    }

    // Ein Betrag gleichmaessig auf `count` Leute, auf den Cent genau: die ersten bekommen den
    // Rest-Cent, damit die Summe stimmt.
    static func equalSplit(_ total: Double, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let all = cents(total)
        let base = all / count
        let remainder = all - base * count
        return (0..<count).map { index in
            amount(cents: base + (index < remainder ? 1 : 0))
        }
    }
}

// Ein Anteil als Prozentsatz -- vorgeschlagen werden der gleiche Anteil aller Mitglieder, die
// Haelfte und alles; jeder andere Wert bis 100 laesst sich tippen. Rein und per `swift`
// pruefbar. **Bezugsgroesse jedes Prozentsatzes ist der ganze Betrag der Buchung**: bei 100 EUR,
// davon 50 aus der Kasse, sind 25 EUR fuer ein Mitglied 25 % -- nicht 50 % vom Rest. Nur der
// gleiche Anteil teilt den Rest ohne Kasse, weil er genau das meint.
nonisolated enum FinanceGroupSplit {
    enum Suggestion: Equatable {
        case equalShare(memberCount: Int)
        case percent(Double)
        // Was noch offen ist, auf den Cent -- beim Uebernehmen der haeufigste Wunsch.
        case rest(cents: Int)
    }

    // Der gleiche Anteil steht vorn, weil er der haeufigste ist -- ausser er faellt mit der
    // Haelfte oder mit allem zusammen, dann gibt es ihn nur einmal.
    static func suggestions(memberCount: Int) -> [Suggestion] {
        var result: [Suggestion] = []
        if memberCount > 2 {
            result.append(.equalShare(memberCount: memberCount))
        }
        result.append(.percent(50))
        result.append(.percent(100))
        return result
    }

    // Beim Uebernehmen kommt "Rest" dazu -- ausser er ist ohnehin alles (dann steht schon
    // "100 %") oder deckt sich mit einem der anderen Vorschlaege: zweimal derselbe Betrag unter
    // zwei Namen verwirrt nur.
    static func claimSuggestions(memberCount: Int, openCents: Int, totalCents: Int, remainderCents: Int) -> [Suggestion] {
        let base = suggestions(memberCount: memberCount)
        guard openCents > 0, openCents < remainderCents else { return base }
        let taken = Set(base.map { cents(for: $0, totalCents: totalCents, remainderCents: remainderCents) })
        guard !taken.contains(openCents) else { return base }
        return base + [.rest(cents: openCents)]
    }

    // `totalCents` ist der ganze Betrag, `remainderCents` das, was nicht aus der Kasse kommt.
    // Der gleiche Anteil ist auf den Cent das, was `equalSplit` dem Ersten gibt; ein Prozentsatz
    // wird kaufmaennisch gerundet.
    static func cents(for suggestion: Suggestion, totalCents: Int, remainderCents: Int) -> Int {
        switch suggestion {
        case .equalShare(let count):
            return FinanceGroupLedger.equalSplit(FinanceGroupLedger.amount(cents: remainderCents), count: count).first.map(FinanceGroupLedger.cents) ?? 0
        case .percent(let value):
            return cents(percent: value, ofCents: totalCents)
        case .rest(let cents):
            return cents
        }
    }

    static func cents(percent: Double, ofCents total: Int) -> Int {
        max(0, Int((Double(total) * percent / 100).rounded()))
    }

    static func percent(cents: Int, ofCents total: Int) -> Double {
        guard total > 0 else { return 0 }
        return Double(cents) * 100 / Double(total)
    }

    // Was jemand als Prozent tippt: Komma oder Punkt, hoechstens 100, nichts Negatives.
    static func parsePercent(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Double(cleaned), value >= 0 else { return nil }
        return min(100, value)
    }

    static func percentString(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    // Der Vorschlag beschriftet sich mit dem, was er ergibt -- bei einer Kasse ist der gleiche
    // Anteil eben nicht ein Drittel des Ganzen.
    static func label(for suggestion: Suggestion, totalCents: Int, remainderCents: Int) -> String {
        let percent: Double
        switch suggestion {
        case .equalShare:
            percent = self.percent(cents: cents(for: suggestion, totalCents: totalCents, remainderCents: remainderCents), ofCents: totalCents)
        case .percent(let value):
            percent = value
        case .rest:
            return String(localized: "Rest")
        }
        return "\(percentString(percent)) %"
    }
}
