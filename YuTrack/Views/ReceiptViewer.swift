import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ReceiptDocument: Identifiable {
    let id: UUID
    let fileName: String
    let typeIdentifier: String
    let data: Data

    init(id: UUID = UUID(), fileName: String, typeIdentifier: String, data: Data) {
        self.id = id
        self.fileName = fileName
        self.typeIdentifier = typeIdentifier
        self.data = data
    }

    init?(_ attachment: TransactionAttachment) {
        guard let data = attachment.data else { return nil }
        self.init(
            id: attachment.id,
            fileName: attachment.fileName,
            typeIdentifier: attachment.typeIdentifier,
            data: data
        )
    }

    var isPDF: Bool {
        UTType(typeIdentifier)?.conforms(to: .pdf) ?? false
    }
}

struct ReceiptViewer: View {
    @Environment(\.dismiss) private var dismiss

    let documents: [ReceiptDocument]
    @State private var selection: UUID?

    init(documents: [ReceiptDocument], initialSelection: UUID? = nil) {
        self.documents = documents
        _selection = State(initialValue: initialSelection ?? documents.first?.id)
    }

    private var currentIndex: Int? {
        documents.firstIndex { $0.id == selection }
    }

    private var navigationTitle: String {
        guard let currentIndex else { return String(localized: "Beleg") }
        return documents[currentIndex].fileName
    }

    var body: some View {
        NavigationStack {
            Group {
                if documents.isEmpty {
                    ContentUnavailableView(
                        "Kein Beleg",
                        systemImage: "doc",
                        description: Text("Zu dieser Buchung ist kein Beleg gespeichert.")
                    )
                } else {
                    TabView(selection: $selection) {
                        ForEach(documents) { document in
                            ReceiptDocumentPage(document: document)
                                .tag(Optional(document.id))
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: documents.count > 1 ? .automatic : .never))
                    .indexViewStyle(.page(backgroundDisplayMode: .interactive))
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
                if documents.count > 1, let currentIndex {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(documents[currentIndex].fileName)
                                .font(.headline)
                                .lineLimit(1)
                            Text("\(currentIndex + 1) von \(documents.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct ReceiptDocumentPage: View {
    let document: ReceiptDocument

    var body: some View {
        if document.isPDF {
            ReceiptPDFView(data: document.data)
        } else if let image = UIImage(data: document.data) {
            ReceiptZoomableImage(image: image)
        } else {
            ContentUnavailableView(
                "Beleg nicht lesbar",
                systemImage: "exclamationmark.triangle",
                description: Text("Die gespeicherte Datei konnte nicht geöffnet werden.")
            )
        }
    }
}

private struct ReceiptPDFView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .systemGroupedBackground
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard view.document?.dataRepresentation() != data else { return }
        view.document = PDFDocument(data: data)
    }
}

// SwiftUI hat kein Zoomen fuer Bilder; UIScrollView liefert Pinch, Doppeltipp und Panning,
// ohne dass die Gesten mit dem Blaettern der TabView kollidieren.
private struct ReceiptZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        context.coordinator.imageView = imageView

        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .systemGroupedBackground
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let imageView = context.coordinator.imageView
        if imageView?.image !== image {
            imageView?.image = image
            scrollView.zoomScale = 1
        }
        context.coordinator.layout(in: scrollView)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerImage(in: scrollView)
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }
            let targetScale = scrollView.zoomScale > scrollView.minimumZoomScale ? scrollView.minimumZoomScale : 3
            scrollView.setZoomScale(targetScale, animated: true)
        }

        func layout(in scrollView: UIScrollView) {
            guard let imageView, let image = imageView.image else { return }
            let bounds = scrollView.bounds.size
            guard bounds.width > 0, bounds.height > 0 else { return }

            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

            imageView.frame = CGRect(origin: .zero, size: size)
            scrollView.contentSize = size
            centerImage(in: scrollView)
        }

        private func centerImage(in scrollView: UIScrollView) {
            guard let imageView else { return }
            let bounds = scrollView.bounds.size
            var frame = imageView.frame
            frame.origin.x = max(0, (bounds.width - frame.width) / 2)
            frame.origin.y = max(0, (bounds.height - frame.height) / 2)
            imageView.frame = frame
        }
    }
}
