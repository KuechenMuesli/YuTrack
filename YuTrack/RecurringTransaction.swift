import Foundation
import SwiftData

@Model
class RecurringTransaction {
    var id: UUID = UUID()
    var title: String
    var amount: Double
    var category: String
    var startDate: Date
    var intervalValue: Int
    var intervalUnitRawValue: String
    var isActive: Bool
    var reminderLeadTimeMinutes: Int?
    var createdAt: Date
    
    init(
        title: String,
        amount: Double,
        category: String,
        startDate: Date,
        intervalValue: Int,
        intervalUnit: RecurringTransactionIntervalUnit,
        isActive: Bool = true,
        reminderLeadTimeMinutes: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.title = title
        self.amount = amount
        self.category = category
        self.startDate = startDate
        self.intervalValue = intervalValue
        self.intervalUnitRawValue = intervalUnit.rawValue
        self.isActive = isActive
        self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
        self.createdAt = createdAt
    }
    
    var intervalUnit: RecurringTransactionIntervalUnit {
        get { RecurringTransactionIntervalUnit(rawValue: intervalUnitRawValue) ?? .month }
        set { intervalUnitRawValue = newValue.rawValue }
    }
    
    var recurrenceDescription: String {
        if intervalValue == 1 {
            intervalUnit.singularTitle
        } else {
            "Alle \(intervalValue) \(intervalUnit.title)"
        }
    }

    var reminderDescription: String {
        guard let reminderLeadTimeMinutes,
              let leadTime = RecurringTransactionReminderLeadTime(minutes: reminderLeadTimeMinutes) else {
            return "Keine Erinnerung"
        }

        return leadTime.title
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
        case .oneHour: "1 Stunde vorher"
        case .threeHours: "3 Stunden vorher"
        case .oneDay: "1 Tag vorher"
        case .threeDays: "3 Tage vorher"
        case .oneWeek: "1 Woche vorher"
        }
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
        case .day: "Tage"
        case .week: "Wochen"
        case .month: "Monate"
        case .year: "Jahre"
        }
    }
    
    var singularTitle: String {
        switch self {
        case .day: "Täglich"
        case .week: "Wöchentlich"
        case .month: "Monatlich"
        case .year: "Jährlich"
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
