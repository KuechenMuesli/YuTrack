import Foundation

// Was hat jemand anderes hinzugefuegt, seit ich zuletzt in der Liste war? Der Stand gehoert zum
// Geraet und nicht zu den Daten: gelesen hat man auf diesem Bildschirm, nicht das Konto. Ueber
// den Server gespiegelt haette ein zweites Geraet als gelesen gegolten, wo niemand hingeschaut hat.
nonisolated enum ShoppingUnread {
    struct Entry: Equatable, Sendable {
        let createdAt: Date
        let createdBy: String?
        let isCompleted: Bool
    }

    // Eigene Artikel zaehlen nie: man weiss, was man selbst aufgeschrieben hat. Abgehakte auch
    // nicht -- wer sie abhakt, hat sie gesehen, und ein Zaehler fuer Erledigtes verwirrt nur.
    static func count(_ entries: [Entry], since: Date?, currentUserID: String?) -> Int {
        // Ohne eigene Kennung wird nicht gezaehlt: sonst gaelten die eigenen Artikel als fremd,
        // solange der erste Abgleich noch laeuft -- und man saehe eine Zahl fuer das, was man
        // gerade selbst aufgeschrieben hat.
        guard let since, let currentUserID else { return 0 }
        return entries.count { entry in
            guard !entry.isCompleted, entry.createdAt > since else { return false }
            guard let createdBy = entry.createdBy else { return false }
            return createdBy != currentUserID
        }
    }
}

nonisolated enum ShoppingUnreadStore {
    private static func key(for listID: UUID) -> String {
        "shoppingLastSeen-\(listID.uuidString)"
    }

    static func lastSeen(listID: UUID, defaults: UserDefaults = .standard) -> Date? {
        let stored = defaults.double(forKey: key(for: listID))
        return stored > 0 ? Date(timeIntervalSince1970: stored) : nil
    }

    static func markSeen(listID: UUID, at date: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: key(for: listID))
    }

    // Eine Liste, die man noch nie geoeffnet hat, ist nicht voller Ungelesenem -- sie ist einfach
    // neu. Ohne diesen Schritt truege nach dem ersten Start jede Liste eine Zahl.
    static func seedIfNeeded(listID: UUID, at date: Date = Date(), defaults: UserDefaults = .standard) {
        guard lastSeen(listID: listID, defaults: defaults) == nil else { return }
        markSeen(listID: listID, at: date, defaults: defaults)
    }

    static func forget(listID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(for: listID))
    }
}
