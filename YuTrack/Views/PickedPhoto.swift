import Photos
import PhotosUI
import SwiftUI

// Ein ausgewaehltes Foto kann auf drei Arten hierher kommen, und keine davon klappt immer:
//
// 1. Als Bilddarstellung (`importedContentType: .image`). Der Regelfall -- PhotosUI wandelt
//    dabei um, was nicht schon JPEG oder PNG ist.
// 2. Als rohe Daten (`public.data`). Die hat nicht jedes Foto; fehlt sie, meldet das System
//    `decode: bad range` und liefert nichts.
// 3. Ueber PhotoKit mit `isNetworkAccessAllowed`. Der einzige Weg fuer ein Bild, das nur in
//    iCloud liegt und auf dem Geraet gar nicht vorhanden ist: die beiden oberen Wege laden es
//    nicht nach, sie scheitern daran.
//
// Der dritte Weg braucht Zugriff auf die Fotos und wird deshalb erst gefragt, wenn die ersten
// beiden nichts geliefert haben -- fuer ein Foto vom Geraet fragt die App nach wie vor nichts.
nonisolated struct PickedPhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            PickedPhoto(data: data)
        }
    }
}

nonisolated enum PhotoImportError: LocalizedError {
    case unavailable(String?)
    case libraryDenied

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason):
            reason ?? String(localized: "Dieses Foto ließ sich nicht laden.")
        case .libraryDenied:
            String(localized: "Ein Foto, das nur in iCloud liegt, braucht Zugriff auf deine Fotos. Erlaube ihn in den Einstellungen oder wähle ein anderes Bild.")
        }
    }
}

nonisolated enum PhotoImport {
    static func data(from item: PhotosPickerItem) async throws -> Data {
        var reason: String?

        do {
            if let photo = try await item.loadTransferable(type: PickedPhoto.self) {
                return photo.data
            }
        } catch {
            reason = error.localizedDescription
        }

        if let data = try? await item.loadTransferable(type: Data.self) {
            return data
        }

        return try await fromPhotoLibrary(item, reason: reason)
    }

    private static func fromPhotoLibrary(_ item: PhotosPickerItem, reason: String?) async throws -> Data {
        guard let identifier = item.itemIdentifier else {
            throw PhotoImportError.unavailable(reason)
        }
        guard await isAuthorized() else {
            throw PhotoImportError.libraryDenied
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw PhotoImportError.unavailable(reason)
        }

        let options = PHImageRequestOptions()
        // Der ganze Punkt dieses Weges: das Bild darf aus iCloud nachgeladen werden.
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current

        let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let resume = SingleResume(continuation)
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                resume(data)
            }
        }

        guard let data else { throw PhotoImportError.unavailable(reason) }
        return data
    }

    private static func isAuthorized() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return status == .authorized || status == .limited
        default:
            return false
        }
    }
}

// PhotoKit ruft seinen Abschlussblock je nach Lieferart mehrfach auf; eine `CheckedContinuation`
// ein zweites Mal fortzusetzen beendet das Programm. Deshalb geht genau die erste Antwort durch.
private nonisolated final class SingleResume: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data?, Never>?

    init(_ continuation: CheckedContinuation<Data?, Never>) {
        self.continuation = continuation
    }

    func callAsFunction(_ data: Data?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: data)
    }
}
