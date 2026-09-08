import PhotosUI
import SwiftUI

// `loadTransferable(type: Data.self)` fragt die rohe `public.data`-Darstellung ab. Die hat nicht
// jedes Foto: bei manchen meldet das System nur
// `Error loading public.data: <decode: bad range for [%@] ...>` und liefert nichts zurueck. Wer
// daraufhin still abbricht, hat aus Sicht des Nutzers ein Foto ausgewaehlt, bei dem einfach
// nichts passiert -- und zwar je nach Foto mal so, mal so.
//
// Ueber `importedContentType: .image` liefert PhotosUI stattdessen eine Bilddarstellung und
// wandelt sie noetigenfalls um. Der Rueckfall auf `Data` bleibt fuer die Faelle, in denen genau
// das klappt.
nonisolated struct PickedPhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            PickedPhoto(data: data)
        }
    }
}

nonisolated extension PhotosPickerItem {
    func loadPhotoData() async -> Data? {
        if let photo = try? await loadTransferable(type: PickedPhoto.self) {
            return photo.data
        }
        return try? await loadTransferable(type: Data.self)
    }
}
