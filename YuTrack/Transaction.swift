import SwiftData
import Foundation

@Model
class Transaction {
	var id: UUID = UUID()
	var title: String = ""
	var amount: Double = 0
	var date: Date = Date()
	var category: String = ""
	var recurrenceID: UUID?
	var notes: String = ""

	@Relationship(deleteRule: .cascade, inverse: \TransactionAttachment.transaction)
	var attachments: [TransactionAttachment] = []

	init(
		title: String,
		amount: Double,
		date: Date,
		category: String,
		recurrenceID: UUID? = nil,
		notes: String = ""
	) {
		self.title = title
		self.amount = amount
		self.date = date
		self.category = category
		self.recurrenceID = recurrenceID
		self.notes = notes
	}
}
