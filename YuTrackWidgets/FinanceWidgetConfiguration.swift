import AppIntents
import Foundation

// Wie bei der Einkaufsliste: die Auswahl kommt **nur** aus dem Schnappschuss. Die Extension kommt
// an den Datenspeicher nicht heran, solange die App nicht mindestens einmal lief.
struct FinanceWidgetTargetOption: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Anzeige" }
    static var defaultQuery = FinanceWidgetTargetQuery()

    static let balanceID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    static var balance: FinanceWidgetTargetOption {
        FinanceWidgetTargetOption(id: balanceID, name: String(localized: "Saldo des Monats"))
    }

    var id: UUID
    var name: String

    var isBalance: Bool { id == Self.balanceID }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct FinanceWidgetTargetQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [FinanceWidgetTargetOption] {
        allOptions().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [FinanceWidgetTargetOption] {
        allOptions()
    }

    // Der Saldo steht als eigene Zeile vorn: ein optionaler Parameter bietet in der
    // Widget-Konfiguration keine Leerzeile an, iOS hakt sonst einfach den ersten Eintrag ab.
    private func allOptions() -> [FinanceWidgetTargetOption] {
        let budgets = (YuTrackWidgetSnapshotStore.read()?.selectableBudgets ?? [])
            .map { FinanceWidgetTargetOption(id: $0.id, name: $0.name) }
        return [.balance] + budgets
    }
}

struct FinanceWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Finanzen" }
    static var description: IntentDescription {
        IntentDescription("Wähle, ob das Widget den Saldo des Monats oder ein Budget zeigt.")
    }

    @Parameter(title: "Anzeige", default: FinanceWidgetTargetOption.balance)
    var target: FinanceWidgetTargetOption?

    var budgetID: UUID? {
        guard let target, !target.isBalance else { return nil }
        return target.id
    }
}
