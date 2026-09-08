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
    case outOfSpace
    case failed

    var errorDescription: String? {
        switch self {
        case .libraryDenied:
            String(localized: "Ein Foto, das nur in iCloud liegt, braucht Zugriff auf deine Fotos. Erlaube ihn in den Einstellungen oder wähle ein anderes Bild.")
        case .outOfSpace:
            String(localized: "Auf dem Gerät ist zu wenig Speicher frei, um dieses Foto aus iCloud zu laden. Gib etwas Speicher frei, oder öffne das Foto einmal in der Fotos-App.")
        case .failed:
            String(localized: "Dieses Foto ließ sich nicht laden. Wähle ein anderes oder nimm eines auf.")
        }
    }
}

// Alle Wege enden bei demselben Grund, nur tief verpackt: das System kann das Bild nicht aus
// iCloud holen, weil kein Platz dafuer da ist. Ohne diesen Blick in die Kette stuende dort eine
// Fehlernummer, mit der niemand etwas anfangen kann.
nonisolated enum PhotoImportDiagnosis {
    static func isOutOfSpace(_ error: Error?) -> Bool {
        var current = error as NSError?
        while let error = current {
            if error.domain == "CloudPhotoLibraryErrorDomain", error.code == 1005 { return true }
            if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
            if error.domain == NSPOSIXErrorDomain, error.code == 28 { return true }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

nonisolated enum PhotoImport {
    static func data(from item: PhotosPickerItem) async throws -> Data {
        var reasons: [String] = []
        var ranOutOfSpace = false

        func note(_ step: String, _ error: Error?) {
            reasons.append("\(step): \(error?.localizedDescription ?? "leer")")
            ranOutOfSpace = ranOutOfSpace || PhotoImportDiagnosis.isOutOfSpace(error)
        }

        do {
            if let photo = try await item.loadTransferable(type: PickedPhoto.self) { return photo.data }
            note("Bilddaten", nil)
        } catch {
            note("Bilddaten", error)
        }

        do {
            if let file = try await item.loadTransferable(type: PickedPhotoFile.self) { return file.data }
            note("Datei", nil)
        } catch {
            note("Datei", error)
        }

        do {
            if let data = try await item.loadTransferable(type: Data.self) { return data }
            note("Rohdaten", nil)
        } catch {
            note("Rohdaten", error)
        }

        do {
            return try await fromPhotoLibrary(item, note: note)
        } catch let error as PhotoImportError {
            print("[YuTrack] Foto nicht geladen -- \(reasons.joined(separator: " | "))")
            if case .libraryDenied = error { throw error }
            throw ranOutOfSpace ? PhotoImportError.outOfSpace : PhotoImportError.failed
        }
    }

    // Der einzige Weg zu einem Bild, das nur in iCloud liegt: die Wege darueber laden nichts nach,
    // sie scheitern daran.
    private static func fromPhotoLibrary(
        _ item: PhotosPickerItem,
        note: (String, Error?) -> Void
    ) async throws -> Data {
        guard let identifier = item.itemIdentifier else {
            note("Mediathek", nil)
            throw PhotoImportError.failed
        }

        guard await isAuthorized() else {
            throw PhotoImportError.libraryDenied
        }

        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            note("Mediathek", nil)
            throw PhotoImportError.failed
        }

        let options = PHImageRequestOptions()
        // Der ganze Punkt dieses Weges: das Bild darf aus iCloud nachgeladen werden.
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.resizeMode = .none

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<(Data?, Error?), Never>) in
            let resume = SingleResume(continuation)
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                resume((data, info?[PHImageErrorKey] as? Error))
            }
        }

        if let data = result.0 { return data }
        note("iCloud", result.1)

        // Letzter Versuch: als fertiges Bild statt als Originaldatei. Fuer manche Aufnahmen --
        // etwa aus geteilten Alben -- liefert PhotoKit ein Bild, aber keine Datei.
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
            note("Bildanfrage", nil)
            throw PhotoImportError.failed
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
    private var continuation: CheckedContinuation<(Data?, Error?), Never>?

    init(_ continuation: CheckedContinuation<(Data?, Error?), Never>) {
        self.continuation = continuation
    }

    func callAsFunction(_ result: (Data?, Error?)) {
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
