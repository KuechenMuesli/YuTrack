import Foundation
import UIKit
import Vision

// Vision liefert die Bounding-Box jeder erkannten Zeile. Aus Groesse und Lage laesst sich ablesen,
// welche Woerter den Artikelnamen bilden -- der `transcript` von `RecognizeDocumentsRequest`, den
// der Belegleser benutzt, wirft beides weg und taugt hier deshalb nicht.
nonisolated enum ShoppingPhotoRecognizer {
    static func words(in data: Data, limit: Int = 14) async -> [ShoppingPhotoWord] {
        guard let image = UIImage(data: data)?.cgImage else { return [] }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [Locale.current.language, Locale(identifier: "de_DE").language]

        guard let observations = try? await request.perform(on: image) else { return [] }

        let lines = observations.compactMap { observation -> ShoppingPhotoTextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox.cgRect
            return ShoppingPhotoTextLine(
                text: candidate.string,
                x: box.origin.x,
                y: box.origin.y,
                width: box.width,
                height: box.height,
                confidence: Double(candidate.confidence)
            )
        }

        return ShoppingPhotoLabelReader.words(from: lines, limit: limit)
    }
}
