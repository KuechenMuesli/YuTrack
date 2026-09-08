import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Ein ausgewaehltes Foto kommt auf mehreren Wegen hierher, und keiner davon klappt immer.
// Deshalb steht hier eine Kette und kein einzelner Aufruf -- und jeder Schritt sagt, woran er
// gescheitert ist: ein Foto, das sich nicht laden laesst, ist sonst nicht von einem zu
// unterscheiden, bei dem die App bloss nichts tut.
//
// Die konkreten Bildtypen stehen vor dem abstrakten `public.image`: der Bildwaehler bietet je
// nach Aufnahme HEIC, JPEG oder PNG an, und CoreTransferable sucht sich die erste Darstellung,
// die passt.
nonisolated struct PickedPhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .jpeg) { PickedPhoto(data: $0) }
        DataRepresentation(importedContentType: .heic) { PickedPhoto(data: $0) }
        DataRepresentation(importedContentType: .heif) { PickedPhoto(data: $0) }
        DataRepresentation(importedContentType: .png) { PickedPhoto(data: $0) }
        DataRepresentation(importedContentType: .tiff) { PickedPhoto(data: $0) }
        DataRepresentation(importedContentType: .image) { PickedPhoto(data: $0) }
    }
}

// Derselbe Inhalt als Datei statt als Datenblock. CoreTransferable geht dafuer einen anderen Weg
// als bei `DataRepresentation`, und der gelingt bei manchen Aufnahmen, wo jener aufgibt.
nonisolated struct PickedPhotoFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            PickedPhotoFile(data: try Data(contentsOf: received.file))
        }
    }
}

nonisolated enum PhotoImportError: LocalizedError {
    case libraryDenied
    case failed([String])

    var errorDescription: String? {
        switch self {
        case .libraryDenied:
            String(localized: "Ein Foto, das nur in iCloud liegt, braucht Zugriff auf deine Fotos. Erlaube ihn in den Einstellungen oder wähle ein anderes Bild.")
        case let .failed(steps):
            String(format: String(localized: "Dieses Foto ließ sich nicht laden: %@"), steps.joined(separator: " · "))
        }
    }
}

nonisolated enum PhotoImport {
    static func data(from item: PhotosPickerItem) async throws -> Data {
        var steps: [String] = []

        let types = item.supportedContentTypes.map(\.identifier).joined(separator: ", ")
        print("[YuTrack] Foto: angebotene Typen: \(types.isEmpty ? "keine" : types)")

        do {
            if let photo = try await item.loadTransferable(type: PickedPhoto.self) {
                return photo.data
            }
            steps.append(String(localized: "Bilddaten leer"))
        } catch {
            steps.append(String(localized: "Bilddaten: \(error.localizedDescription)"))
        }
        print("[YuTrack] Foto: Bilddaten -> \(steps.last ?? "")")

        do {
            if let file = try await item.loadTransferable(type: PickedPhotoFile.self) {
                return file.data
            }
            steps.append(String(localized: "Datei leer"))
        } catch {
            steps.append(String(localized: "Datei: \(error.localizedDescription)"))
        }
        print("[YuTrack] Foto: Datei -> \(steps.last ?? "")")

        if let data = try? await item.loadTransferable(type: Data.self) {
            return data
        }
        steps.append(String(localized: "Rohdaten leer"))
        print("[YuTrack] Foto: Rohdaten -> leer")

        return try await fromPhotoLibrary(item, steps: &steps)
    }

    // Der einzige Weg zu einem Bild, das nur in iCloud liegt: die Wege darueber laden nichts nach,
    // sie scheitern daran.
    private static func fromPhotoLibrary(_ item: PhotosPickerItem, steps: inout [String]) async throws -> Data {
        guard let identifier = item.itemIdentifier else {
            steps.append(String(localized: "keine Fotokennung"))
            print("[YuTrack] Foto: keine Kennung -- Waehler ohne photoLibrary?")
            throw PhotoImportError.failed(steps)
        }

        guard await isAuthorized() else {
            throw PhotoImportError.libraryDenied
        }

        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            steps.append(String(localized: "in der Mediathek nicht gefunden"))
            print("[YuTrack] Foto: Asset \(identifier) nicht gefunden")
            throw PhotoImportError.failed(steps)
        }

        let options = PHImageRequestOptions()
        // Der ganze Punkt dieses Weges: das Bild darf aus iCloud nachgeladen werden.
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.resizeMode = .none

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<(Data?, String?), Never>) in
            let resume = SingleResume(continuation)
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                let error = info?[PHImageErrorKey] as? Error
                resume((data, error?.localizedDescription))
            }
        }

        if let data = result.0 { return data }
        steps.append(String(localized: "iCloud: \(result.1 ?? String(localized: "ohne Angabe"))"))
        print("[YuTrack] Foto: PhotoKit-Daten -> \(result.1 ?? "leer")")

        // Letzter Versuch: als fertiges Bild statt als Datei. Fuer manche Aufnahmen -- etwa aus
        // geteilten Alben -- liefert PhotoKit ein Bild, aber keine Originaldatei.
        let fallback = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let resume = SingleImageResume(continuation)
            let requestOptions = PHImageRequestOptions()
            requestOptions.isNetworkAccessAllowed = true
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.resizeMode = .exact

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: ProfilePhoto.croppingEdge, height: ProfilePhoto.croppingEdge),
                contentMode: .aspectFit,
                options: requestOptions
            ) { image, _ in
                // Ohne Bedingung: wer hier auf die "endgueltige" Antwort wartet und sie nie
                // bekommt, laesst den Aufrufer fuer immer stehen. Die erste Antwort zaehlt.
                resume(image?.jpegData(compressionQuality: 0.9))
            }
        }

        guard let fallback else {
            print("[YuTrack] Foto: PhotoKit-Bild -> leer")
            throw PhotoImportError.failed(steps)
        }
        return fallback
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
    private var continuation: CheckedContinuation<(Data?, String?), Never>?

    init(_ continuation: CheckedContinuation<(Data?, String?), Never>) {
        self.continuation = continuation
    }

    func callAsFunction(_ result: (Data?, String?)) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: result)
    }
}

private nonisolated final class SingleImageResume: @unchecked Sendable {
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
