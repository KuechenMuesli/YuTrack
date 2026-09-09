import Foundation
import SwiftData

// Was von einem Konto in Storage liegt. Aufgeraeumt wird es aus der App und nicht aus der
// Datenbank: Storage laesst kein `delete` auf seinen Tabellen mehr zu und verweist auf die API.
//
// Gesammelt wird aus dem lokalen Bestand -- er spiegelt fuer das eigene Konto, was auf dem Server
// liegt. Was hier nicht steht, bleibt liegen; das ist der Preis dafuer, dass Storage keinen Weg
// ueber SQL mehr anbietet.
nonisolated enum AccountFileCleanup {
    enum File: Equatable, Sendable {
        case profilePhoto(String)
        case shoppingImage(String)
        case financeAttachment(String)
    }

    // Der Pfad des Profilbildes steht nirgends lokal -- er ergibt sich aus der Nutzerkennung,
    // genau wie beim Hochladen (`uploadProfilePhoto`). Wer das dort aendert, aendert es hier mit.
    static func profilePhotoPath(for userID: UUID) -> String {
        "\(userID.uuidString.lowercased())/avatar.jpg"
    }

    @MainActor
    static func files(in context: ModelContext, userID: UUID?) -> [File] {
        var files: [File] = []

        if let userID {
            files.append(.profilePhoto(profilePhotoPath(for: userID)))
        }

        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
        for item in items {
            guard let path = item.remoteImagePath, !path.isEmpty else { continue }
            files.append(.shoppingImage(path))
        }

        let attachments = (try? context.fetch(FetchDescriptor<TransactionAttachment>())) ?? []
        for attachment in attachments {
            guard let path = attachment.remoteStoragePath, !path.isEmpty else { continue }
            files.append(.financeAttachment(path))
        }

        return files
    }
}
