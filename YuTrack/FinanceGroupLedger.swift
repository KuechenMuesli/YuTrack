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

    // Der Stand der Kasse: Einzahlungen hinein, der Kassenanteil der Ausgaben heraus.
    static func potBalance(_ entries: [Entry]) -> Double {
        let total = entries.reduce(0) { sum, entry in
            switch entry.kind {
            case .deposit: sum + cents(entry.amount)
            case .expense: sum - cents(entry.potAmount)
            }
        }
        return amount(cents: total)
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
