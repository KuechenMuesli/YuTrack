import CryptoKit
import Foundation
import SwiftData

// Ob ein Durchgang ueber eine Art von Datensatz ueberhaupt etwas finden kann. Der Takt holt alle
// acht Sekunden alles vom Server; ist dort nichts anders als beim letzten Mal und hier seitdem
// nichts gespeichert worden, gibt es nichts zu vergleichen -- und der Durchgang ueber den
// oertlichen Bestand faellt aus. Bei ein paar tausend Gewichten war genau dieser Durchgang das,
// was alle acht Sekunden das Scrollen anhielt.
@MainActor
struct SyncPassMarks {
    struct Mark: Equatable {
        let remote: UInt64?
        let local: Int
    }

    private var settled: [String: Mark] = [:]

    // `nil` heisst: seit dem letzten abgeschlossenen Durchgang hat sich weder dort noch hier
    // etwas getan.
    func pending<Model: PersistentModel>(_ type: Model.Type, remote: UInt64? = nil) -> Mark? {
        let mark = Mark(remote: remote, local: LocalChangeLog.shared.generation(of: type))
        return settled[Schema.entityName(for: type)] == mark ? nil : mark
    }

    // Nur ein Durchgang ohne Fehler zaehlt: was nicht hochgeladen werden konnte, soll der
    // naechste Takt noch einmal versuchen, auch wenn sich sonst nichts bewegt hat.
    mutating func settle<Model: PersistentModel>(_ type: Model.Type, _ mark: Mark, succeeded: Bool) {
        guard succeeded else { return }
        settled[Schema.entityName(for: type)] = mark
    }
}

nonisolated protocol RemoteRecord {
    var id: UUID { get }
    var updatedAt: Date { get }
    var deletedAt: Date? { get }
}

nonisolated enum RemoteSignature {
    // Unabhaengig von der Reihenfolge, in der der Server die Zeilen liefert: die Summe der
    // einzelnen Werte statt einer Kette.
    static func of<Row: RemoteRecord>(_ rows: [Row]) -> UInt64 {
        var total = UInt64(rows.count)
        for row in rows {
            var hasher = Hasher()
            hasher.combine(row.id)
            hasher.combine(row.updatedAt)
            hasher.combine(row.deletedAt)
            total &+= UInt64(bitPattern: Int64(hasher.finalize()))
        }
        return total
    }
}

// Der Inhaltsabdruck eines Bildes oder Belegs, gemerkt je Datensatz. Ihn bei jedem Takt neu zu
// bilden hiess, jede Datei alle acht Sekunden vom Datentraeger zu lesen und zu hashen -- bei
// Belegen von ein paar Megabyte ein spuerbarer Stillstand im Leerlauf. Ungueltig wird ein Eintrag
// nur, wenn genau dieser Datensatz gespeichert wurde.
@MainActor
final class BlobDigestCache {
    private struct Entry {
        let digest: String?
    }

    private var entries: [PersistentIdentifier: Entry] = [:]

    init() {
        LocalChangeLog.shared.onSave { [weak self] changes in
            self?.invalidate(changes)
        }
    }

    func digest(of model: some PersistentModel, data: () -> Data?) -> String? {
        let id = model.persistentModelID
        if let entry = entries[id] {
            return entry.digest
        }
        let digest = data().map(ShoppingSyncFingerprint.image)
        entries[id] = Entry(digest: digest)
        return digest
    }

    func remember(_ model: some PersistentModel, digest: String?) {
        entries[model.persistentModelID] = Entry(digest: digest)
    }

    private func invalidate(_ changes: ModelSaveChanges) {
        guard let identifiers = changes.identifiers else {
            entries.removeAll()
            return
        }
        for id in identifiers {
            entries[id] = nil
        }
    }
}

// Wie lange ein Stueck Arbeit den Hauptthread hielt -- gemeldet nur, wenn es ins Bild faellt.
// Ein Abgleich, der 120 ms braucht, ist sonst nur als Ruckler zu sehen und nirgends zu lesen.
@MainActor
enum MainThreadCost {
    static let threshold: TimeInterval = 0.016

    static func measure<T>(_ label: @autoclosure () -> String, _ work: () throws -> T) rethrows -> T {
        let start = ContinuousClock.now
        let result = try work()
        let elapsed = start.duration(to: .now)
        if elapsed > .milliseconds(16) {
            let milliseconds = Int(elapsed / .milliseconds(1))
            print("[YuTrack] \(label()): \(milliseconds) ms auf dem Hauptthread")
        }
        return result
    }
}

nonisolated extension RemoteShoppingList: RemoteRecord {}
nonisolated extension RemoteShoppingItem: RemoteRecord {}
nonisolated extension RemoteTransaction: RemoteRecord {}
nonisolated extension RemoteTransactionCategory: RemoteRecord {}
nonisolated extension RemoteRecurringTransaction: RemoteRecord {}
nonisolated extension RemoteFinanceBudget: RemoteRecord {}
nonisolated extension RemoteTransactionAttachment: RemoteRecord {}
nonisolated extension RemoteFoodLog: RemoteRecord {}
nonisolated extension RemoteWeightLog: RemoteRecord {}
nonisolated extension RemoteFoodLogDayStatus: RemoteRecord {}
nonisolated extension RemoteDailyCalorieTarget: RemoteRecord {}
nonisolated extension RemoteCustomFoodRecipe: RemoteRecord {}
nonisolated extension RemoteFoodIconRule: RemoteRecord {}
nonisolated extension RemoteFoodServingRule: RemoteRecord {}
nonisolated extension RemoteFinanceGroup: RemoteRecord {}
nonisolated extension RemoteFinanceGroupTransaction: RemoteRecord {}
nonisolated extension RemoteFinanceGroupShare: RemoteRecord {}
nonisolated extension RemoteFinanceGroupCategoryRule: RemoteRecord {}
nonisolated extension RemoteFinanceGroupCategory: RemoteRecord {}
nonisolated extension RemoteFinanceGroupAttachment: RemoteRecord {}
nonisolated extension RemoteFinanceSavingsPot: RemoteRecord {}
nonisolated extension RemoteFinanceSavingsPotTransfer: RemoteRecord {}
nonisolated extension RemoteFinanceInvestment: RemoteRecord {}
nonisolated extension RemoteFinanceInvestmentEntry: RemoteRecord {}
nonisolated extension RemoteFinanceRecurringPlan: RemoteRecord {}
