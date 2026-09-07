import Foundation
import UIKit
import Vision

// Vision liefert die Bounding-Box jeder erkannten Zeile. Deren Hoehe ist das Signal, an dem sich
// der Artikelname erkennen laesst -- der `transcript` von `RecognizeDocumentsRequest`, den der
// Belegleser benutzt, wirft sie weg und taugt hier deshalb nicht.
nonisolated enum ShoppingPhotoRecognizer {
    static func candidates(in data: Data, limit: Int = 5) async -> [String] {
        guard let image = UIImage(data: data)?.cgImage else { return [] }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [Locale.current.language, Locale(identifier: "de_DE").language]

        guard let observations = try? await request.perform(on: image) else { return [] }

        let lines = observations.compactMap { observation -> ShoppingPhotoTextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return ShoppingPhotoTextLine(
                text: candidate.string,
                relativeHeight: observation.boundingBox.cgRect.height,
                confidence: Double(candidate.confidence)
            )
        }

        return ShoppingPhotoLabelReader.candidates(from: lines, limit: limit)
    }
}
