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
	// Frei vergebene Schlagworte, als eine Zeichenkette am Datensatz -- siehe `FinanceTagList`.
	var tagsRaw: String = ""

	var tags: [String] {
		get { FinanceTagList.decode(tagsRaw) }
		set { tagsRaw = FinanceTagList.encode(newValue) }
	}

	// CloudKit verlangt to-many-Beziehungen optional; nach aussen bleibt es ein Array.
	@Relationship(deleteRule: .cascade, inverse: \TransactionAttachment.transaction)
	var attachmentsValue: [TransactionAttachment]?

	var attachments: [TransactionAttachment] {
		get { attachmentsValue ?? [] }
		set { attachmentsValue = newValue }
	}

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
