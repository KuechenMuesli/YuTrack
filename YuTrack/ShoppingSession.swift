import Foundation
import Observation

@Observable
final class ShoppingSessionStore {
    static let shared = ShoppingSessionStore()

    private enum Keys {
        static let activeListID = "activeShoppingSessionListID"
        static let startedAt = "activeShoppingSessionStartedAt"
    }

    private let defaults: UserDefaults

    private(set) var activeListID: UUID?
    // Ab wann der Einkauf laeuft. Ohne diesen Zeitpunkt liesse sich ein Artikel, den jemand
    // waehrend des Einkaufs nachtraegt, nicht von den uebrigen unterscheiden.
    private(set) var startedAt: Date?
    var visibleListID: UUID?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        activeListID = defaults.string(forKey: Keys.activeListID).flatMap(UUID.init(uuidString:))
        let started = defaults.double(forKey: Keys.startedAt)
        startedAt = started > 0 ? Date(timeIntervalSince1970: started) : nil
    }

    var isRunning: Bool {
        activeListID != nil
    }

    func isRunning(for listID: UUID) -> Bool {
        activeListID == listID
    }

    func start(_ listID: UUID) {
        activeListID = listID
        startedAt = Date()
        defaults.set(listID.uuidString, forKey: Keys.activeListID)
        defaults.set(startedAt?.timeIntervalSince1970 ?? 0, forKey: Keys.startedAt)
    }

    func end() {
        activeListID = nil
        startedAt = nil
        defaults.removeObject(forKey: Keys.activeListID)
        defaults.removeObject(forKey: Keys.startedAt)
    }

    func endIfRunning(for listID: UUID) {
        guard isRunning(for: listID) else { return }
        end()
    }
}
