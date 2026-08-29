import UIKit
import UniformTypeIdentifiers

// Die Extension zeigt bewusst keine Oberflaeche: Ein Beleg soll mit einem Tippen in der App
// landen. Sie legt die Datei im geteilten Container ab und oeffnet YuTrack; gelingt das Oeffnen
// nicht, findet die App die Datei beim naechsten Start.
class ShareViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        Task {
            let stored = await storeSharedFiles()
            if stored {
                openHostApp()
            }
            finish()
        }
    }

    private func storeSharedFiles() async -> Bool {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var stored = false

        for item in items {
            for provider in item.attachments ?? [] {
                if let payload = await load(from: provider) {
                    SharedReceiptInbox.store(data: payload.data, fileName: payload.fileName)
                    stored = true
                }
            }
        }

        return stored
    }

    private func load(from provider: NSItemProvider) async -> (data: Data, fileName: String)? {
        for type in [UTType.pdf, UTType.image, UTType.fileURL, UTType.data] {
            guard provider.hasItemConformingToTypeIdentifier(type.identifier) else { continue }
            if let payload = await loadItem(from: provider, type: type) {
                return payload
            }
        }
        return nil
    }

    private func loadItem(from provider: NSItemProvider, type: UTType) async -> (data: Data, fileName: String)? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                switch item {
                case let url as URL:
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: (data, url.lastPathComponent))
                case let data as Data:
                    let suggested = provider.suggestedName ?? "Beleg"
                    let ext = type.preferredFilenameExtension ?? "dat"
                    let name = suggested.contains(".") ? suggested : "\(suggested).\(ext)"
                    continuation.resume(returning: (data, name))
                case let image as UIImage:
                    guard let data = image.jpegData(compressionQuality: 0.9) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: (data, "\(provider.suggestedName ?? "Beleg").jpg"))
                default:
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // Eine Share Extension hat keinen Zugriff auf UIApplication; der Weg zur App fuehrt ueber
    // den Extension-Kontext.
    private func openHostApp() {
        extensionContext?.open(SharedReceiptInbox.openURL, completionHandler: nil)
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
