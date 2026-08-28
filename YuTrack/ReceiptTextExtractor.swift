import CoreGraphics
import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

nonisolated enum ReceiptTextExtractor {
    static func text(from data: Data, typeIdentifier: String) async -> String? {
        if UTType(typeIdentifier)?.conforms(to: .pdf) == true {
            return await pdfText(from: data)
        }
        return await imageText(from: data)
    }

    private static func pdfText(from data: Data) async -> String? {
        guard let document = PDFDocument(data: data) else { return nil }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }

            if let embedded = page.string, embedded.filter(\.isLetter).count >= 20 {
                pages.append(embedded)
            } else if let rendered = render(page), let recognized = await imageText(from: rendered) {
                pages.append(recognized)
            }
        }

        let joined = pages.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = min(renderScale, maximumRenderEdge / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return page.thumbnail(of: size, for: .mediaBox).cgImage
    }

    private static func imageText(from data: Data) async -> String? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        return await imageText(from: image)
    }

    private static func imageText(from image: CGImage) async -> String? {
        let request = RecognizeDocumentsRequest()
        guard let observations = try? await request.perform(on: image) else { return nil }

        let transcript = observations
            .map(\.document.text.transcript)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return transcript.isEmpty ? nil : transcript
    }

    private static let renderScale: CGFloat = 3
    private static let maximumRenderEdge: CGFloat = 4000
}
