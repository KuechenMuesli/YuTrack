import AppIntents
import Foundation

struct ShoppingWidgetListOption: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Einkaufsliste" }
    static var defaultQuery = ShoppingWidgetListQuery()

    var id: UUID
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct ShoppingWidgetListQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [ShoppingWidgetListOption] {
        allOptions().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ShoppingWidgetListOption] {
        allOptions()
    }

    private func allOptions() -> [ShoppingWidgetListOption] {
        guard let snapshot = YuTrackWidgetSnapshotStore.read() else { return [] }
        return snapshot.selectableLists.compactMap { state in
            guard let listID = state.listID else { return nil }
            return ShoppingWidgetListOption(id: listID, name: state.listName)
        }
    }
}

struct ShoppingWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Einkaufsliste" }
    static var description: IntentDescription {
        IntentDescription("Wähle, welche Liste das Widget zeigt.")
    }

    @Parameter(title: "Liste")
    var list: ShoppingWidgetListOption?

    var listID: UUID? { list?.id }
}
