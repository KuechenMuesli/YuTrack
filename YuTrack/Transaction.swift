import SwiftData
import Foundation

@Model
class Transaction {
	var id: UUID = UUID()
	var title: String
	var amount: Double
	var date: Date
	var category: String
	var recurrenceID: UUID?
	
	init(title: String, amount: Double, date: Date, category: String, recurrenceID: UUID? = nil) {
		self.title = title
		self.amount = amount
		self.date = date
		self.category = category
		self.recurrenceID = recurrenceID
	}
}
