import Foundation
import SwiftUI

struct YuTrackWidgetSnapshot: Codable {
    struct CalorieState: Codable {
        var day: Date
        var consumed: Int
        var goal: Int
        var protein: Double
        var proteinGoal: Double
        var fat: Double
        var fatGoal: Double
        var carbohydrates: Double
        var carbohydrateGoal: Double
    }

    struct ShoppingEntry: Codable, Identifiable {
        var id: UUID
        var name: String
        var quantityText: String
        var isQuantityOne: Bool
        var categoryName: String
    }

    struct ShoppingState: Codable, Identifiable {
        var listName: String
        var openCount: Int
        var completedCount: Int
        var entries: [ShoppingEntry]
        var listID: UUID?

        var id: UUID { listID ?? UUID() }
    }

    var updatedAt: Date
    var themeID: String
    var calories: CalorieState
    var shopping: ShoppingState
    var shoppingLists: [ShoppingState]?

    var accent: Color {
        ShoppingLiveActivityTheme(rawValue: themeID)?.primaryAccent ?? ShoppingLiveActivityTheme.standard.primaryAccent
    }

    var caloriesAreFromToday: Bool {
        Calendar.current.isDateInToday(calories.day)
    }

    var selectableLists: [ShoppingState] {
        shoppingLists ?? [shopping]
    }

    func shoppingState(forListID listID: UUID?) -> ShoppingState {
        guard let listID else { return shopping }
        return selectableLists.first { $0.listID == listID } ?? shopping
    }
}

enum YuTrackWidgetSnapshotStore {
    static let appGroupIdentifier = "group.Paul-Simon.YuTrack"
    static let snapshotKey = "widgetSnapshot"

    static func read() -> YuTrackWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier),
              let data = defaults.data(forKey: snapshotKey) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(YuTrackWidgetSnapshot.self, from: data)
    }
}

extension YuTrackWidgetSnapshot {
    static let placeholder = YuTrackWidgetSnapshot(
        updatedAt: Date(),
        themeID: ShoppingLiveActivityTheme.standard.rawValue,
        calories: CalorieState(
            day: Calendar.current.startOfDay(for: Date()),
            consumed: 1450,
            goal: 2200,
            protein: 96,
            proteinGoal: 150,
            fat: 48,
            fatGoal: 70,
            carbohydrates: 152,
            carbohydrateGoal: 240
        ),
        shopping: ShoppingState(
            listName: "Meine Liste",
            openCount: 5,
            completedCount: 3,
            entries: [
                ShoppingEntry(id: UUID(), name: "Tomaten", quantityText: "500 g", isQuantityOne: false, categoryName: "Obst & Gemüse"),
                ShoppingEntry(id: UUID(), name: "Milch", quantityText: "2 l", isQuantityOne: false, categoryName: "Kühlregal"),
                ShoppingEntry(id: UUID(), name: "Brot", quantityText: "1 Stück", isQuantityOne: true, categoryName: "Trockenware"),
                ShoppingEntry(id: UUID(), name: "Kaffee", quantityText: "1 Packung", isQuantityOne: true, categoryName: "Trockenware"),
                ShoppingEntry(id: UUID(), name: "Sprudel", quantityText: "1 Kasten", isQuantityOne: true, categoryName: "Getränke")
            ],
            listID: nil
        ),
        shoppingLists: nil
    )
}

enum YuTrackWidgetLink {
    static let calories = URL(string: "yutrack://calories")!
    static let addTransaction = URL(string: "yutrack://finance/add")!

    static func shopping(listID: UUID?) -> URL {
        shoppingURL(path: "", listID: listID)
    }

    static func addItem(listID: UUID?) -> URL {
        shoppingURL(path: "/add", listID: listID)
    }

    static func startShopping(listID: UUID?) -> URL {
        shoppingURL(path: "/start", listID: listID)
    }

    private static func shoppingURL(path: String, listID: UUID?) -> URL {
        var components = URLComponents()
        components.scheme = "yutrack"
        components.host = "shopping"
        components.path = path
        if let listID {
            components.queryItems = [URLQueryItem(name: "list", value: listID.uuidString)]
        }
        return components.url ?? URL(string: "yutrack://shopping")!
    }
}
