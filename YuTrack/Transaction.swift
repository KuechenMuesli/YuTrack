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
	// Der Anteil an einer Gruppenausgabe, aus dem diese Buchung entstand -- siehe
	// `FinanceGroupMirror`. Sie folgt ihm und verschwindet mit ihm.
	var groupShareID: UUID?
	var savingsPotID: UUID?
	// Von aussen angelegt (Wallet-Automation) und noch nicht angesehen. Bewusst nur lokal: der
	// Fingerabdruck des Abgleichs kennt das Feld nicht, und wer es dort aufnimmt, muss beide
	// Seiten anfassen.
	var needsReview: Bool = false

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
