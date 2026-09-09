import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

nonisolated struct PendingReceiptAttachment: Identifiable, Sendable {
    let id = UUID()
    let data: Data
    let fileName: String
    let typeIdentifier: String
}

enum ReceiptSourceOption: String, CaseIterable, Identifiable {
    case scanner = "Bon scannen"
    case photos = "Aus Fotos wählen"
    case files = "Datei wählen"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .scanner: String(localized: "Bon scannen")
        case .photos: String(localized: "Aus Fotos wählen")
        case .files: String(localized: "Datei wählen")
        }
    }

    var systemImageName: String {
        switch self {
        case .scanner: "doc.viewfinder"
        case .photos: "photo.on.rectangle"
        case .files: "folder"
        }
    }

    var isAvailable: Bool {
        self != .scanner || VNDocumentCameraViewController.isSupported
    }
}

struct ReceiptDocumentScanner: UIViewControllerRepresentable {
    let onScan: (Data) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan, onCancel: onCancel)
    }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onScan: (Data) -> Void
        private let onCancel: () -> Void

        init(onScan: @escaping (Data) -> Void, onCancel: @escaping () -> Void) {
            self.onScan = onScan
            self.onCancel = onCancel
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            guard scan.pageCount > 0,
                  let data = scan.imageOfPage(at: 0).jpegData(compressionQuality: 0.85) else {
                onCancel()
                return
            }
            onScan(data)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            onCancel()
        }
    }
}

struct ReceiptAttachmentThumbnail: View {
    let typeIdentifier: String
    let data: Data?

    @State private var pdfPreview: UIImage?

    private var isPDF: Bool {
        UTType(typeIdentifier)?.conforms(to: .pdf) ?? false
    }

    private var image: UIImage? {
        guard let data, !isPDF else { return pdfPreview }
        return UIImage(data: data)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: isPDF ? "doc.text" : "doc.richtext")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))
        .task(id: data?.count) {
            guard isPDF, let data else { return }
            let rendered = await Task.detached(priority: .utility) {
                ReceiptThumbnailRenderer.firstPagePNG(ofPDF: data, size: CGSize(width: 88, height: 88))
            }.value
            guard let rendered else { return }
            pdfPreview = UIImage(data: rendered)
        }
    }
}

// Gibt PNG-Daten statt eines UIImage zurueck, damit das Ergebnis die Grenze zum Hintergrund-Task
// als Sendable-Wert passieren kann.
nonisolated enum ReceiptThumbnailRenderer {
    static func firstPagePNG(ofPDF data: Data, size: CGSize) -> Data? {
        guard let page = PDFDocument(data: data)?.page(at: 0) else { return nil }
        return page.thumbnail(of: size, for: .cropBox).pngData()
    }

    static func downscaledImage(_ data: Data, longestEdge: CGFloat) -> Data? {
        guard let image = UIImage(data: data) else { return nil }

        let currentEdge = max(image.size.width, image.size.height)
        guard currentEdge > longestEdge else { return data }

        let scale = longestEdge / currentEdge
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.8)
    }
}
