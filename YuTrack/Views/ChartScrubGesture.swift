import Charts
import SwiftUI
import UIKit

// Diagramme in einer scrollenden Liste: ein Tipp waehlt, Halten waehlt sofort und wandert dann
// mit dem Finger, ein blosses Ziehen scrollt weiter.
//
// Bewusst UIKit-Erkenner und keine SwiftUI-Gesten: `LongPressGesture` und `DragGesture` halten
// die Beruehrung fest, bevor irgendetwas erkannt ist -- die Liste darunter bekam sie nie, und
// ueber dem Diagramm liess sich nicht scrollen. Ein `UILongPressGestureRecognizer` laesst den
// Wisch der Liste durch, solange er nicht eingerastet ist, und sperrt ihn erst danach.
struct ChartScrubRecognizer: UIViewRepresentable {
    static let holdDuration: TimeInterval = 0.3

    var onTap: (CGPoint) -> Void
    var onScrubBegan: (CGPoint) -> Void
    var onScrubChanged: (CGPoint) -> Void
    var onScrubEnded: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = Self.holdDuration
        hold.allowableMovement = 12
        view.addGestureRecognizer(hold)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: hold)
        view.addGestureRecognizer(tap)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.recognizer = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(recognizer: self)
    }

    final class Coordinator: NSObject {
        var recognizer: ChartScrubRecognizer
        private let haptic = UIImpactFeedbackGenerator(style: .medium)

        init(recognizer: ChartScrubRecognizer) {
            self.recognizer = recognizer
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            recognizer.onTap(gesture.location(in: gesture.view))
        }

        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            let location = gesture.location(in: gesture.view)
            switch gesture.state {
            case .began:
                haptic.impactOccurred(intensity: 0.9)
                recognizer.onScrubBegan(location)
            case .changed:
                recognizer.onScrubChanged(location)
            case .ended, .cancelled, .failed:
                recognizer.onScrubEnded()
            default:
                break
            }
        }
    }
}

extension View {
    // Fuer Charts: legt den Erkenner ueber das Diagramm und rechnet die Beruehrung in die
    // x-Koordinate der Zeichenflaeche um -- `selectXValue` und `value(atX:)` rechnen dort, nicht
    // am linken Rand der Achse. `chartXSelection` bleibt daneben stehen, denn dort hinein
    // schreibt `proxy.selectXValue`.
    func chartTapOrHoldSelection(
        tap: @escaping (ChartProxy, CGFloat) -> Void,
        scrubBegan: @escaping (ChartProxy, CGFloat) -> Void,
        scrubChanged: @escaping (ChartProxy, CGFloat) -> Void,
        scrubEnded: @escaping (ChartProxy) -> Void
    ) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                let plotOriginX = proxy.plotFrame.map { geometry[$0].origin.x } ?? 0
                ChartScrubRecognizer(
                    onTap: { tap(proxy, $0.x - plotOriginX) },
                    onScrubBegan: { scrubBegan(proxy, $0.x - plotOriginX) },
                    onScrubChanged: { scrubChanged(proxy, $0.x - plotOriginX) },
                    onScrubEnded: { scrubEnded(proxy) }
                )
            }
        }
    }
}
