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

enum ShoppingWidgetAction: String, AppEnum {
    case startShopping
    case addItem

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Aktion" }

    static var caseDisplayRepresentations: [ShoppingWidgetAction: DisplayRepresentation] {
        [
            .startShopping: DisplayRepresentation(title: "Einkauf starten", image: .init(systemName: "cart.fill")),
            .addItem: DisplayRepresentation(title: "Artikel hinzufügen", image: .init(systemName: "plus"))
        ]
    }

    var symbolName: String {
        switch self {
        case .startShopping: return "cart.fill"
        case .addItem: return "plus"
        }
    }

    // Auf dem Sperrbildschirm steht kein Kopf mehr daneben, der die Liste benennt - das Symbol
    // muss dort beides sagen: worum es geht und was ein Tippen tut.
    var accessorySymbolName: String {
        switch self {
        case .startShopping: return "cart.fill"
        case .addItem: return "cart.badge.plus"
        }
    }

    func url(listID: UUID?) -> URL {
        switch self {
        case .startShopping: return YuTrackWidgetLink.startShopping(listID: listID)
        case .addItem: return YuTrackWidgetLink.addItem(listID: listID)
        }
    }
}

struct ShoppingWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Einkaufsliste" }
    static var description: IntentDescription {
        IntentDescription("Wähle, welche Liste das Widget zeigt und was der Knopf auslöst.")
    }

    @Parameter(title: "Liste", default: ShoppingWidgetListOption.lastUsed)
    var list: ShoppingWidgetListOption?

    @Parameter(title: "Aktion", default: .startShopping)
    var action: ShoppingWidgetAction

    var listID: UUID? {
        guard let list, !list.isLastUsed else { return nil }
        return list.id
    }
}
