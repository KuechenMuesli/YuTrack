import Charts
import SwiftUI
import UIKit

// Diagramme in einer scrollenden Liste: ein Tipp waehlt, Halten und Ziehen wandert mit, ein
// blosses Ziehen scrollt weiter. Die eingebaute Auswahlgeste von Charts nimmt jede Beruehrung an
// sich -- wer nach unten zu den Buchungen wollte, musste ums Diagramm herumgreifen.
//
// Beide Gesten laufen nebeneinander, weil ein Tipp sonst nie faellt: ein Finger, der liegen
// bleibt, ist fuer die Tipp-Geste bis zum Loslassen noch ein moeglicher Tipp, und die Halte-Geste
// kaeme nie an die Reihe. Das Loslassen nach dem Halten meldet deshalb auch die Tipp-Geste --
// `isScrubbing` bleibt bis zum naechsten Durchlauf stehen, damit der Tipp dann nichts tut.
@MainActor
final class ChartScrubState {
    fileprivate var isScrubbing = false

    init() {}
}

enum ChartScrubGesture {
    static let holdDuration: TimeInterval = 0.3

    static func make(
        _ state: ChartScrubState,
        tap: @escaping (CGPoint) -> Void,
        scrub: @escaping (CGPoint) -> Void,
        scrubEnded: @escaping () -> Void
    ) -> some Gesture {
        let hold = LongPressGesture(minimumDuration: holdDuration, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if !state.isScrubbing {
                    state.isScrubbing = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                }
                if let drag {
                    scrub(drag.location)
                }
            }
            .onEnded { _ in
                guard state.isScrubbing else { return }
                scrubEnded()
                Task { @MainActor in
                    state.isScrubbing = false
                }
            }

        let tapGesture = SpatialTapGesture(coordinateSpace: .local)
            .onEnded { value in
                guard !state.isScrubbing else { return }
                tap(value.location)
            }

        return hold.simultaneously(with: tapGesture)
    }
}

extension View {
    // Fuer Charts: ersetzt die eingebaute Auswahlgeste. `chartXSelection` bleibt daneben stehen,
    // denn dort hinein schreibt `proxy.selectXValue`.
    func chartTapOrHoldSelection(
        _ state: ChartScrubState,
        tap: @escaping (ChartProxy, CGPoint) -> Void,
        scrub: @escaping (ChartProxy, CGPoint) -> Void,
        scrubEnded: @escaping (ChartProxy) -> Void
    ) -> some View {
        chartGesture { proxy in
            ChartScrubGesture.make(
                state,
                tap: { tap(proxy, $0) },
                scrub: { scrub(proxy, $0) },
                scrubEnded: { scrubEnded(proxy) }
            )
        }
    }
}
