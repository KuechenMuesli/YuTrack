import Foundation
import SwiftData
import UniformTypeIdentifiers

@Model
class TransactionAttachment {
    var id: UUID = UUID()
    var fileName: String = ""
    var typeIdentifier: String = ""
    var createdAt: Date = Date()

    @Attribute(.externalStorage) var data: Data?

    var transaction: Transaction?
    // Wo die Datei auf dem Server liegt. Gesetzt nach dem Hochladen und beim Empfangen -- ist er
    // gesetzt und `data` leer, steht der Download aus.
    var remoteStoragePath: String?
    // Gesetzt, wenn dieser Beleg zu einer **wiederkehrenden** Buchung gehoert und damit an jeder
    // ihrer Instanzen haengt. Alle Kopien tragen denselben Wert -- daran erkennt der Abgleich mit
    // den Geschwistern, welche Instanz ihn noch nicht hat. Eine Beziehung zur Vorlage waere der
    // zweite Elternteil eines Belegs; die Zeile auf dem Server traegt aber genau eine Buchung.
    var sharedID: UUID?

    init(
        fileName: String = "",
        typeIdentifier: String = "",
        data: Data? = nil,
        transaction: Transaction? = nil,
        createdAt: Date = Date()
    ) {
        self.fileName = fileName
        self.typeIdentifier = typeIdentifier
        self.data = data
        self.transaction = transaction
        self.createdAt = createdAt
    }

    var contentType: UTType? {
        UTType(typeIdentifier)
    }

    var isPDF: Bool {
        contentType?.conforms(to: .pdf) ?? false
    }

    var isImage: Bool {
        contentType?.conforms(to: .image) ?? false
    }
}
