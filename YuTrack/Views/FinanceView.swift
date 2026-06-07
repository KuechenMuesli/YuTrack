import SwiftUI
import SwiftData

struct FinanceView: View {
	// Holt alle Transaktionen, sortiert nach Datum absteigend
	@Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]
	@Environment(\.modelContext) private var modelContext // Für Datenbank-Operationen (Insert/Delete)
	
	@State private var showingAddSheet = false // Reaktivität: Steuert das Modal
	
	var body: some View {
		NavigationStack {
			List(transactions) { transaction in
				HStack {
					Text(transaction.title)
					Spacer()
					Text(String(format: "%.2f €", transaction.amount))
						.foregroundStyle(transaction.amount < 0 ? .red : .green)
				}
			}
			.navigationTitle("Finanzen")
			.toolbar {
				Button("Plus") {
					showingAddSheet = true
				}
			}
			.sheet(isPresented: $showingAddSheet) {
				// Hier kommt später dein Formular zum Hinzufügen rein
				Text("Formular für neue Transaktion")
			}
		}
	}
}
