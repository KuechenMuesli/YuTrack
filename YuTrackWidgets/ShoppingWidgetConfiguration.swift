import AppIntents
import Foundation

struct ShoppingWidgetListOption: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Einkaufsliste" }
    static var defaultQuery = ShoppingWidgetListQuery()

    static let lastUsedID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    static var lastUsed: ShoppingWidgetListOption {
        ShoppingWidgetListOption(id: lastUsedID, name: String(localized: "Zuletzt benutzte"))
    }

    var id: UUID
    var name: String

    var isLastUsed: Bool { id == Self.lastUsedID }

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
        let lists = (YuTrackWidgetSnapshotStore.read()?.selectableLists ?? []).compactMap { state in
            state.listID.map { ShoppingWidgetListOption(id: $0, name: state.listName) }
        }
        return [.lastUsed] + lists
    }
}

struct ShoppingWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Einkaufsliste" }
    static var description: IntentDescription {
        IntentDescription("Wähle, welche Liste das Widget zeigt.")
    }

    @Parameter(title: "Liste", default: ShoppingWidgetListOption.lastUsed)
    var list: ShoppingWidgetListOption?

    var listID: UUID? {
        guard let list, !list.isLastUsed else { return nil }
        return list.id
    }
}
