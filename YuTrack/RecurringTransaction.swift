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
    var createdAt: Date
    
    init(
        title: String,
        amount: Double,
        category: String,
        startDate: Date,
        intervalValue: Int,
        intervalUnit: RecurringTransactionIntervalUnit,
        isActive: Bool = true,
        createdAt: Date = Date()
    ) {
        self.title = title
        self.amount = amount
        self.category = category
        self.startDate = startDate
        self.intervalValue = intervalValue
        self.intervalUnitRawValue = intervalUnit.rawValue
        self.isActive = isActive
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
