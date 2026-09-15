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

// Ein Beleg verlaesst die App als Datei mit richtigem Namen und richtiger Endung -- egal ob
// Foto, PDF oder etwas anderes. Das Teilen-Blatt bekommt eine Datei-URL, nicht rohe Daten:
// nur so heisst der Beleg beim Empfaenger "Bon.jpg" statt "Dokument" und laesst sich in Dateien
// sichern, drucken oder in Fotos ablegen.
nonisolated enum ReceiptExport {
    static func fileName(for document: ReceiptDocument) -> String {
        fileName(base: document.fileName, typeIdentifier: document.typeIdentifier)
    }

    static func fileName(base: String, typeIdentifier: String) -> String {
        var name = base
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        if name.isEmpty { name = String(localized: "Beleg") }
        guard let preferred = UTType(typeIdentifier)?.preferredFilenameExtension, !preferred.isEmpty else { return name }
        let existing = (name as NSString).pathExtension.lowercased()
        if existing == preferred.lowercased() || UTType(filenameExtension: existing)?.conforms(to: UTType(typeIdentifier) ?? .data) == true {
            return name
        }
        return name + "." + preferred
    }

    private static var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "Belege", directoryHint: .isDirectory)
    }

    static func temporaryFile(for document: ReceiptDocument) throws -> URL {
        let folder = directory.appending(path: document.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: fileName(for: document))
        if !FileManager.default.fileExists(atPath: url.path) {
            try document.data.write(to: url, options: .atomic)
        }
        return url
    }

    static func removeTemporaryFiles() {
        try? FileManager.default.removeItem(at: directory)
    }
}

struct ReceiptViewer: View {
    @Environment(\.dismiss) private var dismiss

    let documents: [ReceiptDocument]
    @State private var selection: UUID?
    @State private var exportURL: URL?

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
                if let exportURL {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Beleg teilen")
                    }
                }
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
            // Die Datei entsteht, sobald ein Beleg zu sehen ist, nicht erst beim Tippen -- das
            // Teilen-Blatt will sein Element sofort. Beim Blaettern wechselt sie mit.
            .task(id: selection) {
                guard let currentIndex else { exportURL = nil; return }
                exportURL = try? ReceiptExport.temporaryFile(for: documents[currentIndex])
            }
            .onDisappear {
                ReceiptExport.removeTemporaryFiles()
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

    func makeUIView(context: Context) -> ReceiptZoomableImageView {
        ReceiptZoomableImageView(image: image)
    }

    func updateUIView(_ view: ReceiptZoomableImageView, context: Context) {
        view.setImage(image)
    }
}

// Eingepasst wird in `layoutSubviews`, nicht beim Erzeugen: zu diesem Zeitpunkt steht die
// endgueltige Groesse noch nicht fest, und ohne erneutes Einpassen bleibt das Bild vergroessert.
final class ReceiptZoomableImageView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var fittedSize: CGSize = .zero

    init(image: UIImage) {
        super.init(frame: .zero)

        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)

        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        backgroundColor = .systemGroupedBackground
        contentInsetAdjustmentBehavior = .never

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) wird nicht verwendet")
    }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        fittedSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        if bounds.size != fittedSize {
            fittedSize = bounds.size
            fitImage()
        }
        centerImage()
    }

    private func fitImage() {
        guard let image = imageView.image,
              bounds.width > 0, bounds.height > 0,
              image.size.width > 0, image.size.height > 0 else { return }

        zoomScale = 1

        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
    }

    private func centerImage() {
        guard contentSize.width > 0, contentSize.height > 0 else { return }
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        let target = zoomScale > minimumZoomScale ? minimumZoomScale : 3
        setZoomScale(target, animated: true)
    }
}
