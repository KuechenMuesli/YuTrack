import Foundation

// Angepinnte Gruppen stehen direkt in der Finanzuebersicht, die Gruppenuebersicht laesst sich
// ueberspringen. Sie gehoeren zum Geraet (`UserDefaults`), nicht zu den Daten: was man vorn
// haben will, entscheidet man auf diesem Bildschirm. Die Reihenfolge ist die des Anpinnens.
// Eine Markierung, die man einmal angetippt hat, meldet sich nicht weiter: sie hat ihren Zweck
// erfuellt. Der Stand gehoert zum Geraet, wie das Gesehene bei Listen und Gruppen.
nonisolated enum FinanceMentionAcknowledgements {
    static let key = "financeMentionsAcknowledged"

    static func acknowledged(defaults: UserDefaults = .standard) -> Set<UUID> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    static func isAcknowledged(_ transactionID: UUID, defaults: UserDefaults = .standard) -> Bool {
        acknowledged(defaults: defaults).contains(transactionID)
    }

    static func acknowledge(_ transactionID: UUID, defaults: UserDefaults = .standard) {
        var ids = acknowledged(defaults: defaults)
        guard ids.insert(transactionID).inserted else { return }
        defaults.set(ids.map { $0.uuidString.lowercased() }.sorted(), forKey: key)
    }
}

nonisolated enum FinanceGroupPins {
    static let key = "pinnedFinanceGroupIDs"

    static func decode(_ raw: String) -> [UUID] {
        raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    static func encode(_ ids: [UUID]) -> String {
        ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
    }

    static func contains(_ raw: String, _ id: UUID) -> Bool {
        decode(raw).contains(id)
    }

    static func toggled(_ raw: String, _ id: UUID) -> String {
        var ids = decode(raw)
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.append(id)
        }
        return encode(ids)
    }
}
