import Foundation

nonisolated enum HealthExportKind: String, CaseIterable, Sendable {
    case energy
    case protein
    case fat
    case carbohydrates
    case bodyMass
}

nonisolated struct HealthExportEntry: Equatable, Sendable {
    let id: UUID
    let fingerprint: String
}

nonisolated struct HealthExportPlan: Equatable, Sendable {
    let save: [UUID]
    let delete: [UUID]

    var isEmpty: Bool { save.isEmpty && delete.isEmpty }
}

// Dieselbe Idee wie `ShoppingShareRecords.plan`: verglichen wird ein Fingerabdruck des lokalen
// Eintrags mit dem, der zuletzt nach Health ging. Ohne ihn muesste bei jedem Abgleich der ganze
// Bestand neu geschrieben werden -- und ein geaenderter Eintrag bliebe in Health der alte.
nonisolated enum HealthExportPlanner {
    // Steckt im Fingerabdruck. Aendert sich, was oder wie geschrieben wird, zwingt eine neue
    // Nummer alle Eintraege einmal durch den Export, ohne dass jemand etwas zuruecksetzen muss.
    static let fingerprintVersion = 1

    static func foodFingerprint(
        calories: Int,
        proteinGrams: Double?,
        fatGrams: Double?,
        carbohydrateGrams: Double?,
        date: Date,
        name: String
    ) -> String {
        [
            "v\(fingerprintVersion)",
            "kcal:\(calories)",
            "p:\(number(proteinGrams))",
            "f:\(number(fatGrams))",
            "c:\(number(carbohydrateGrams))",
            "t:\(seconds(date))",
            "n:\(name)"
        ].joined(separator: "|")
    }

    static func weightFingerprint(weightKilograms: Double, date: Date) -> String {
        [
            "v\(fingerprintVersion)",
            "kg:\(number(weightKilograms))",
            "t:\(seconds(date))"
        ].joined(separator: "|")
    }

    // `presentInHealth` ist `nil`, wenn sich der Bestand in Health nicht lesen laesst -- Health
    // beantwortet eine verweigerte Leseerlaubnis mit einer leeren Antwort, nicht mit einem Fehler.
    // Dann wird nur nach Fingerabdruck geschrieben und **nichts** geloescht: ein leeres Ergebnis
    // hiesse sonst "alles weg" und raeumte die Health-Daten des Nutzers ab.
    static func plan(
        desired: [HealthExportEntry],
        stored: [UUID: String],
        presentInHealth: Set<UUID>?
    ) -> HealthExportPlan {
        let save = desired
            .filter { entry in
                if stored[entry.id] != entry.fingerprint { return true }
                guard let presentInHealth else { return false }
                return !presentInHealth.contains(entry.id)
            }
            .map(\.id)

        guard let presentInHealth else {
            return HealthExportPlan(save: save, delete: [])
        }

        let wanted = Set(desired.map(\.id))
        let delete = presentInHealth.subtracting(wanted).sorted { $0.uuidString < $1.uuidString }
        return HealthExportPlan(save: save, delete: delete)
    }

    // Ein Eintrag wird zu mehreren Health-Datensaetzen (Energie, Protein, Fett, Kohlenhydrate),
    // die je eine eigene Kennung brauchen. Der Eintrag bleibt darin erkennbar, damit sich aus dem
    // Health-Bestand wieder auf die Eintraege schliessen laesst.
    static func syncIdentifier(for id: UUID, kind: HealthExportKind) -> String {
        "\(id.uuidString)#\(kind.rawValue)"
    }

    static func logID(fromSyncIdentifier identifier: String) -> UUID? {
        guard let separator = identifier.firstIndex(of: "#") else { return UUID(uuidString: identifier) }
        return UUID(uuidString: String(identifier[identifier.startIndex..<separator]))
    }

    private static func number(_ value: Double?) -> String {
        guard let value else { return "-" }
        return String(format: "%.3f", value)
    }

    private static func seconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970.rounded())
    }
}
