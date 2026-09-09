import Foundation

// Der Satz, der auf dem Sperrbildschirm steht. Rein und deshalb isoliert pruefbar -- genau wie
// `ShoppingUnreadSummary`, denn hier gehen Einzahl und Mehrzahl gleich an zwei Stellen
// auseinander: bei den Personen und bei den Artikeln.
nonisolated enum ShoppingItemNotificationText {
    // Mehr als drei Artikel aufzuzaehlen sprengt jede Mitteilung -- ab dann steht "und weitere".
    static let namedItemLimit = 3

    static func body(names: [String], items: [String], listName: String) -> String? {
        guard !items.isEmpty else { return nil }

        let template = names.count > 1
            ? String(localized: "%1$@ haben %2$@ zu %3$@ hinzugefügt.")
            : String(localized: "%1$@ hat %2$@ zu %3$@ hinzugefügt.")

        return String(format: template, who(names), what(items), listName)
    }

    static func who(_ names: [String]) -> String {
        switch names.count {
        case 0:
            String(localized: "Jemand")
        case 1:
            names[0]
        case 2:
            String(format: String(localized: "%1$@ und %2$@"), names[0], names[1])
        default:
            String(format: String(localized: "%1$@ und %2$lld weitere"), names[0], names.count - 1)
        }
    }

    static func what(_ items: [String]) -> String {
        if items.count > namedItemLimit {
            let listed = items.prefix(namedItemLimit).joined(separator: ", ")
            return String(format: String(localized: "%1$@ und weitere"), listed)
        }
        switch items.count {
        case 1:
            return items[0]
        case 2:
            return String(format: String(localized: "%1$@ und %2$@"), items[0], items[1])
        default:
            let listed = items.dropLast().joined(separator: ", ")
            return String(format: String(localized: "%1$@ und %2$@"), listed, items[items.count - 1])
        }
    }
}

// Wer mehrere Sachen hintereinander aufschreibt, soll nicht mehrere Mitteilungen ausloesen. Der
// Stapel sammelt sie deshalb und wird erst nach einer Ruhezeit zugestellt; jeder weitere Artikel
// in dieser Zeit verschiebt die Zustellung nach hinten und steht im selben Satz.
nonisolated struct ShoppingItemNotificationBatch: Codable, Equatable, Sendable {
    var itemNames: [String]
    var actorNames: [String]
    var firesAt: Date

    // Der Satz nennt hoechstens drei Artikel und danach "und weitere" -- alles darueber hinaus zu
    // behalten hiesse, eine unbegrenzte Liste in die `UserDefaults` zu schreiben.
    static let keptItemNames = ShoppingItemNotificationText.namedItemLimit + 1
    static let keptActorNames = 4
}

nonisolated enum ShoppingItemNotificationBatcher {
    // Ein bereits zugestellter Stapel faengt von vorn an: sonst stuende der eben verschickte
    // Artikel in der naechsten Mitteilung noch einmal.
    static func merged(
        _ existing: ShoppingItemNotificationBatch?,
        addingItems items: [String],
        by actor: String?,
        now: Date,
        window: TimeInterval
    ) -> ShoppingItemNotificationBatch? {
        let added = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !added.isEmpty else { return existing }

        let open = existing.flatMap { $0.firesAt > now ? $0 : nil }
        var itemNames = (open?.itemNames ?? []) + added
        if itemNames.count > ShoppingItemNotificationBatch.keptItemNames {
            itemNames = Array(itemNames.prefix(ShoppingItemNotificationBatch.keptItemNames))
        }

        var actorNames = open?.actorNames ?? []
        if let actor = actor?.trimmingCharacters(in: .whitespacesAndNewlines),
           !actor.isEmpty,
           !actorNames.contains(actor),
           actorNames.count < ShoppingItemNotificationBatch.keptActorNames {
            actorNames.append(actor)
        }

        return ShoppingItemNotificationBatch(
            itemNames: itemNames,
            actorNames: actorNames,
            firesAt: now.addingTimeInterval(window)
        )
    }
}

nonisolated enum ShoppingItemNotificationStore {
    private static func batchKey(for listID: UUID) -> String {
        "shoppingItemNotificationBatch-\(listID.uuidString)"
    }

    // Ob eine Liste ueberhaupt melden darf, gehoert zum Geraet und nicht zur Liste: die Liste
    // gehoert allen Mitgliedern, die Entscheidung "hier will ich das hoeren" nur einem. Dasselbe
    // Argument wie beim Ungelesen-Stand.
    private static func enabledKey(for listID: UUID) -> String {
        "shoppingItemNotificationsEnabled-\(listID.uuidString)"
    }

    static func batch(for listID: UUID, defaults: UserDefaults = .standard) -> ShoppingItemNotificationBatch? {
        guard let data = defaults.data(forKey: batchKey(for: listID)) else { return nil }
        return try? JSONDecoder().decode(ShoppingItemNotificationBatch.self, from: data)
    }

    static func store(_ batch: ShoppingItemNotificationBatch, for listID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(batch) else { return }
        defaults.set(data, forKey: batchKey(for: listID))
    }

    static func clearBatch(for listID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: batchKey(for: listID))
    }

    static func isEnabled(listID: UUID, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey(for: listID)) as? Bool ?? true
    }

    static func setEnabled(_ isEnabled: Bool, listID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: enabledKey(for: listID))
    }

    static func forget(listID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: batchKey(for: listID))
        defaults.removeObject(forKey: enabledKey(for: listID))
    }
}

nonisolated struct ShoppingItemArrival: Sendable {
    let listID: UUID
    let listName: String
    let itemName: String
    let createdBy: UUID?
}
