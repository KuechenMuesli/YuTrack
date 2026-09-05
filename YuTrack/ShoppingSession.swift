import Foundation
import Observation

@Observable
final class ShoppingSessionStore {
    static let shared = ShoppingSessionStore()

    private enum Keys {
        static let activeListID = "activeShoppingSessionListID"
    }

    private let defaults: UserDefaults

    private(set) var activeListID: UUID?
    var visibleListID: UUID?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        activeListID = defaults.string(forKey: Keys.activeListID).flatMap(UUID.init(uuidString:))
    }

    var isRunning: Bool {
        activeListID != nil
    }

    func isRunning(for listID: UUID) -> Bool {
        activeListID == listID
    }

    func start(_ listID: UUID) {
        activeListID = listID
        defaults.set(listID.uuidString, forKey: Keys.activeListID)
    }

    func end() {
        activeListID = nil
        defaults.removeObject(forKey: Keys.activeListID)
    }

    func endIfRunning(for listID: UUID) {
        guard isRunning(for: listID) else { return }
        end()
    }
}
