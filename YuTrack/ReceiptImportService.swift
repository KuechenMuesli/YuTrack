import Foundation
import UIKit
import UniformTypeIdentifiers

nonisolated struct ReceiptDraft: Sendable {
    let data: Data
    let fileName: String
    let typeIdentifier: String
    let recognizedText: String?
    let suggestion: ReceiptSuggestion
}

nonisolated enum ReceiptImportService {
    static func makeDraft(
        data: Data,
        typeIdentifier: String,
        fileName: String,
        categoryNames: [String],
        knownMerchants: [ReceiptKnownMerchant]
    ) async -> ReceiptDraft {
        let prepared = prepare(data: data, typeIdentifier: typeIdentifier, fileName: fileName)
        let text = await ReceiptTextExtractor.text(from: prepared.data, typeIdentifier: prepared.typeIdentifier)

        guard let text else {
            return ReceiptDraft(
                data: prepared.data,
                fileName: prepared.fileName,
                typeIdentifier: prepared.typeIdentifier,
                recognizedText: nil,
                suggestion: ReceiptSuggestion(
                    merchant: nil,
                    amount: nil,
                    categoryName: nil,
                    shouldRememberCategory: false
                )
            )
        }

        let suggestion = await ReceiptInterpreter.interpret(
            text: text,
            categoryNames: categoryNames,
            knownMerchants: knownMerchants
        )

        return ReceiptDraft(
            data: prepared.data,
            fileName: prepared.fileName,
            typeIdentifier: prepared.typeIdentifier,
            recognizedText: text,
            suggestion: suggestion
        )
    }

    static func prepare(
        data: Data,
        typeIdentifier: String,
        fileName: String
    ) -> (data: Data, typeIdentifier: String, fileName: String) {
        guard UTType(typeIdentifier)?.conforms(to: .pdf) != true,
              let image = UIImage(data: data) else {
            return (data, typeIdentifier, fileName)
        }

        guard let downscaled = downscaled(image), let encoded = downscaled.jpegData(compressionQuality: 0.75) else {
            return (data, typeIdentifier, fileName)
        }

        guard encoded.count < data.count else {
            return (data, typeIdentifier, fileName)
        }

        let baseName = (fileName as NSString).deletingPathExtension
        let name = baseName.isEmpty ? "Bon" : baseName
        return (encoded, UTType.jpeg.identifier, "\(name).jpg")
    }

    private static func downscaled(_ image: UIImage) -> UIImage? {
        let longestEdge = max(image.size.width, image.size.height)
        guard longestEdge > maximumEdge else { return image }

        let scale = maximumEdge / longestEdge
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static let maximumEdge: CGFloat = 2000
}
