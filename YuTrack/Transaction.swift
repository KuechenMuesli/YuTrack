import SwiftData
import Foundation

@Model
class Transaction {
	var id: UUID = UUID()
	var title: String
	var amount: Double
	var date: Date
	var category: String
	
	init(title: String, amount: Double, date: Date, category: String) {
		self.title = title
		self.amount = amount
		self.date = date
		self.category = category
	}
}
