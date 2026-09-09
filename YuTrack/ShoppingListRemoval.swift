import Foundation
import SwiftData

// Eine Liste, die jemand anderem gehoert, wird **verlassen** und nicht geloescht. Der Unterschied
// ist nicht kosmetisch: geloescht traegt der Abgleich einen Grabstein ein, und die Liste ist fuer
// alle weg -- auch fuer den Eigentuemer. Der Server weist das inzwischen ab
// (`guard_shopping_list_deletion`); hier steht die Seite, die es gar nicht erst versucht.
@MainActor
enum ShoppingListRemoval {
    static func isGuest(_ list: ShoppingList) -> Bool {
        ShoppingMemberDirectory.shared.isShared(listID: list.id)
            && !ShoppingMemberDirectory.shared.isOwner(of: list.id)
    }

    // Name, Symbol, Layout und Einladungen: das darf der Eigentuemer und der Admin. Die Frage
    // lautet bewusst "gehoert die Liste jemand anderem, dem ich nicht als Admin zuarbeite" und
    // nicht "bin ich Eigentuemer" -- eine gerade angelegte eigene Liste kennt noch keine
    // Mitgliederzeile und waere sonst faelschlich fremd.
    static func canManageList(_ list: ShoppingList) -> Bool {
        !isGuest(list) || ShoppingMemberDirectory.shared.canManageMembers(of: list.id)
    }

    // Die Reihenfolge ist die Sache: erst der Server, dann der geeinigte Stand, dann der lokale
    // Bestand. Umgekehrt speichert das Loeschen, `didSave` stoesst das Hochladen an, und der
    // Planer sieht "hier weg, dort bekannt" -- genau den Grabstein, den es zu vermeiden gilt.
    static func leave(_ list: ShoppingList, in context: ModelContext) async -> String? {
        guard let userID = ShoppingMemberDirectory.shared.currentUserID else {
            return String(localized: "Dafür musst du angemeldet sein.")
        }

        let listID = list.id
        let itemIDs = list.items.map(\.id)

        do {
            try await BackendEnvironment.shared.shopping.removeMember(userID: userID, fromList: listID)
        } catch {
            return error.localizedDescription
        }

        await ShoppingSyncEngine.shared.forgetSyncState(listID: listID, itemIDs: itemIDs)
        ShoppingPurchaseHistory.deleteEvents(forListID: listID, in: context)
        ShoppingUnreadStore.forget(listID: listID)
        context.delete(list)
        try? context.save()
        return nil
    }
}
