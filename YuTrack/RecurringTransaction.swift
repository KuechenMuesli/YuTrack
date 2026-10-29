import Foundation
import SwiftData

@Model
class RecurringTransaction {
    var id: UUID = UUID()
    var title: String = ""
    var amount: Double = 0
    var category: String = ""
    var startDate: Date = Date()
    var intervalValue: Int = 0
    var intervalUnitRawValue: String = ""
    var isActive: Bool = true
    // Vorgaenger der Liste unten: eine einzelne Erinnerung. Bleibt als Quelle der Migration
    // (ShoppingDataMigrations, Schritt 4) stehen und wird sonst nirgends mehr gelesen.
    var reminderLeadTimeMinutes: Int?
    var reminderLeadTimesRaw: String = ""
    // Schlagworte gehoeren zur Vorlage, nicht zur einzelnen Instanz: sie beschreiben, *was* hier
    // wiederkehrt. Eine neu angelegte Instanz bekommt sie deshalb von hier -- wie Titel und
    // Kategorie auch. Wie bei `Transaction.tagsRaw` als eine Zeichenkette.
    var tagsRaw: String = ""
    var savingsPotID: UUID?
    var excludedFromFixedCosts: Bool = false
    var createdAt: Date = Date()
    
    init(
        title: String,
        amount: Double,
        category: String,
        startDate: Date,
        intervalValue: Int,
        intervalUnit: RecurringTransactionIntervalUnit,
        isActive: Bool = true,
        reminderLeadTimes: [RecurringTransactionReminderLeadTime] = [],
        createdAt: Date = Date()
    ) {
        self.title = title
        self.amount = amount
        self.category = category
        self.startDate = startDate
        self.intervalValue = intervalValue
        self.intervalUnitRawValue = intervalUnit.rawValue
        self.isActive = isActive
        self.reminderLeadTimesRaw = RecurringTransactionReminderLeadTime.encode(reminderLeadTimes)
        self.createdAt = createdAt
    }
    
    var tags: [String] {
        get { FinanceTagList.decode(tagsRaw) }
        set { tagsRaw = FinanceTagList.encode(newValue) }
    }

    var intervalUnit: RecurringTransactionIntervalUnit {
        get { RecurringTransactionIntervalUnit(rawValue: intervalUnitRawValue) ?? .month }
        set { intervalUnitRawValue = newValue.rawValue }
    }
    
    var recurrenceDescription: String {
        if intervalValue == 1 {
            intervalUnit.singularTitle
        } else {
            String(localized: "Alle \(intervalValue) \(intervalUnit.title)")
        }
    }

    var reminderLeadTimes: [RecurringTransactionReminderLeadTime] {
        get { RecurringTransactionReminderLeadTime.decode(reminderLeadTimesRaw) }
        set { reminderLeadTimesRaw = RecurringTransactionReminderLeadTime.encode(newValue) }
    }

    var reminderDescription: String {
        let leadTimes = reminderLeadTimes
        guard !leadTimes.isEmpty else { return String(localized: "Keine Erinnerung") }
        return leadTimes.map(\.title).joined(separator: ", ")
    }
}

enum RecurringTransactionReminderLeadTime: Int, CaseIterable, Identifiable, Codable {
    case oneHour = 60
    case threeHours = 180
    case oneDay = 1440
    case threeDays = 4320
    case oneWeek = 10080

    var id: Self { self }

    init?(minutes: Int) {
        guard let value = Self.allCases.first(where: { $0.rawValue == minutes }) else { return nil }
        self = value
    }

    var title: String {
        switch self {
        case .oneHour: String(localized: "1 Stunde vorher")
        case .threeHours: String(localized: "3 Stunden vorher")
        case .oneDay: String(localized: "1 Tag vorher")
        case .threeDays: String(localized: "3 Tage vorher")
        case .oneWeek: String(localized: "1 Woche vorher")
        }
    }

    // Reihenfolge ist die des Nutzers, nicht sortiert -- eine gerade angelegte Zeile soll nicht
    // wegspringen, sobald man ihren Zeitraum aendert.
    static func decode(_ raw: String) -> [RecurringTransactionReminderLeadTime] {
        var seen = Set<Int>()
        return raw
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { seen.insert($0).inserted }
            .compactMap { RecurringTransactionReminderLeadTime(minutes: $0) }
    }

    static func encode(_ leadTimes: [RecurringTransactionReminderLeadTime]) -> String {
        var seen = Set<Int>()
        return leadTimes
            .filter { seen.insert($0.rawValue).inserted }
            .map { String($0.rawValue) }
            .joined(separator: ",")
    }
}

enum RecurringTransactionIntervalUnit: String, CaseIterable, Identifiable, Codable {
    case day
    case week
    case month
    case year
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .day: String(localized: "Tage")
        case .week: String(localized: "Wochen")
        case .month: String(localized: "Monate")
        case .year: String(localized: "Jahre")
        }
    }
    
    var singularTitle: String {
        switch self {
        case .day: String(localized: "Täglich")
        case .week: String(localized: "Wöchentlich")
        case .month: String(localized: "Monatlich")
        case .year: String(localized: "Jährlich")
        }
    }
    
    var calendarComponent: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}
