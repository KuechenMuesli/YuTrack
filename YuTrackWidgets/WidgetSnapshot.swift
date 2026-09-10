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

    // Neu und deshalb optional: ein Widget kann aelter sein als die App, die den Schnappschuss
    // schreibt -- ein Pflichtfeld liesse das Decodieren dort scheitern.
    struct FinanceBudgetState: Codable, Identifiable {
        var id: UUID
        var name: String
        var spent: Double
        var limit: Double
        var periodTitle: String
    }

    struct FinanceState: Codable {
        // Stehen die Finanzen hinter Face ID, traegt der Schnappschuss **keine** Zahlen. Er liegt
        // im geteilten Container, den die Extension jederzeit lesen kann; ein Saldo darin haette
        // die Sperre ausgehebelt, bevor ueberhaupt ein Widget ihn zeichnet.
        var isLocked: Bool
        var income: Double
        var expenses: Double
        var budgets: [FinanceBudgetState]
    }

    var updatedAt: Date
    var themeID: String
    var calories: CalorieState
    var shopping: ShoppingState
    var shoppingLists: [ShoppingState]?
    var finance: FinanceState?
    // Ob die bezahlten Bereiche gerade gesperrt sind. Optional wie jedes neue Feld: Widget und App
    // sind zwischen zwei Installationen verschieden alt, und ein Pflichtfeld zerbraeche das
    // Decodieren. Fehlt es, gilt nicht gesperrt -- im Zweifel offen.
    //
    // Ist es gesetzt, stehen in `calories` und `finance` **keine Zahlen**: der Schnappschuss liegt
    // im geteilten Container, den die Extension jederzeit lesen kann -- dieselbe Ueberlegung wie
    // bei `finance.isLocked`. Der Einkauf bleibt vollstaendig, er ist der kostenlose Teil.
    var requiresPro: Bool?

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

    var selectableBudgets: [FinanceBudgetState] {
        finance?.budgets ?? []
    }

    func budgetState(forID id: UUID?) -> FinanceBudgetState? {
        guard let id else { return nil }
        return selectableBudgets.first { $0.id == id }
    }
}

extension YuTrackWidgetSnapshot.FinanceState {
    var balance: Double { income - expenses }
}

extension YuTrackWidgetSnapshot.FinanceBudgetState {
    var isExceeded: Bool { spent > limit }

    // Der Balken laeuft nur bis zum Anschlag; um wie viel darueber, sagt der Text daneben --
    // dasselbe Verhalten wie in der Budget-Uebersicht der App.
    var fraction: Double {
        guard limit > 0 else { return 0 }
        return min(spent / limit, 1)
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
        shoppingLists: nil,
        finance: FinanceState(
            isLocked: false,
            income: 2480,
            expenses: 1743.20,
            budgets: [
                FinanceBudgetState(id: UUID(), name: "Ernährung", spent: 312.40, limit: 400, periodTitle: "diesen Monat"),
                FinanceBudgetState(id: UUID(), name: "Freizeit", spent: 96, limit: 80, periodTitle: "diesen Monat"),
                FinanceBudgetState(id: UUID(), name: "Mobilität", spent: 41.90, limit: 120, periodTitle: "diesen Monat")
            ]
        )
    )
}

enum YuTrackWidgetLink {
    static let calories = URL(string: "yutrack://calories")!
    static let addTransaction = URL(string: "yutrack://finance/add")!
    static let finance = URL(string: "yutrack://finance")!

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
