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
