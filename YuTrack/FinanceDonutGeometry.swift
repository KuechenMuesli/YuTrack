import CoreGraphics
import Foundation

// Die Geometrie des Kuchendiagramms der Finanzen, ohne Swift Charts. Charts baute fuer den
// Ring bei jedem Erscheinen des Finanz-Tabs ein halbe Sekunde lang auf dem Hauptthread -- fuer
// sieben Sektoren, die sich mit ein paar Kreisboegen selbst zeichnen lassen.
//
// Winkel laufen im Uhrzeigersinn ab zwoelf Uhr, in Bogenmass. Die Boegen sind Polygonzuege statt
// `addArc`: dessen Drehsinn ist in der gespiegelten Bildschirmebene eine Falle, ein Polygonzug
// mit zwei Grad Schrittweite ist bei diesem Radius nicht vom Kreis zu unterscheiden.
nonisolated enum FinanceDonutGeometry {
    struct Span: Equatable {
        let start: Double
        let end: Double
    }

    // Die Anteile als Winkel, in der Reihenfolge der Betraege.
    static func spans(amounts: [Double]) -> [Span] {
        let total = amounts.reduce(0, +)
        guard total > 0 else { return amounts.map { _ in Span(start: 0, end: 0) } }
        var start = 0.0
        return amounts.map { amount in
            let end = start + amount / total * 2 * .pi
            defer { start = end }
            return Span(start: start, end: end)
        }
    }

    // Welcher Sektor unter einem Punkt liegt -- nach dem Winkel allein, wie die Auswahl von
    // Charts: auch ein Tipp auf die Mitte oder knapp neben den Ring trifft den Sektor davor.
    static func index(at point: CGPoint, center: CGPoint, spans: [Span]) -> Int? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        guard dx != 0 || dy != 0 else { return spans.isEmpty ? nil : 0 }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        return spans.firstIndex { angle >= $0.start && angle < $0.end } ?? (spans.isEmpty ? nil : spans.count - 1)
    }

    static func point(center: CGPoint, radius: Double, angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
    }

    // Ein Ringsektor mit abgerundeten Ecken, wie ihn Charts mit `cornerRadius` zeichnet. Die
    // vier Ecken sind Viertelkreise, die den Ring und die Kante beruehren: aussen mit dem
    // Mittelpunkt auf dem Radius `outer - r`, innen auf `inner + r`; der Winkelversatz zur Kante
    // ist jeweils `asin(r / Mittelpunktsradius)`. Zu schmale Sektoren bekommen eine kleinere
    // Rundung, sonst kreuzten sich die Ecken.
    static func sectorPath(
        center: CGPoint,
        innerRadius: Double,
        outerRadius: Double,
        span: Span,
        cornerRadius: Double,
        angularInset: Double
    ) -> CGPath {
        let path = CGMutablePath()
        guard outerRadius > innerRadius, span.end > span.start else { return path }

        let insetAngle = outerRadius > 0 ? angularInset / outerRadius : 0
        let a0 = span.start + insetAngle
        let a1 = span.end - insetAngle
        guard a1 > a0 else { return path }
        let sweep = a1 - a0

        let ringWidth = outerRadius - innerRadius
        let innerCenterRadius = innerRadius + min(cornerRadius, ringWidth / 2)
        var r = min(cornerRadius, ringWidth / 2, innerCenterRadius * sin(min(sweep / 2, .pi / 2)) * 0.98)
        if r < 0.25 { r = 0 }
        let outerCenter = outerRadius - r
        let innerCenter = innerRadius + r
        let outerOffset = r > 0 ? asin(r / outerCenter) : 0
        let innerOffset = r > 0 ? asin(r / innerCenter) : 0

        var points: [CGPoint] = []
        func arc(radius: Double, from: Double, to: Double, around origin: CGPoint) {
            let steps = max(2, Int(ceil(abs(to - from) / (2 * .pi / 180))))
            for step in 0...steps {
                let angle = from + (to - from) * Double(step) / Double(steps)
                points.append(point(center: origin, radius: radius, angle: angle))
            }
        }

        // Aussen entlang, im Uhrzeigersinn.
        arc(radius: outerRadius, from: a0 + outerOffset, to: a1 - outerOffset, around: center)
        if r > 0 {
            let cornerEndOuter = point(center: center, radius: outerCenter, angle: a1 - outerOffset)
            arc(radius: r, from: a1 - outerOffset, to: a1 + .pi / 2, around: cornerEndOuter)
            let cornerEndInner = point(center: center, radius: innerCenter, angle: a1 - innerOffset)
            arc(radius: r, from: a1 + .pi / 2, to: a1 - innerOffset + .pi, around: cornerEndInner)
        }
        // Innen zurueck, gegen den Uhrzeigersinn.
        arc(radius: innerRadius, from: a1 - innerOffset, to: a0 + innerOffset, around: center)
        if r > 0 {
            let cornerStartInner = point(center: center, radius: innerCenter, angle: a0 + innerOffset)
            arc(radius: r, from: a0 + innerOffset + .pi, to: a0 + 3 * .pi / 2, around: cornerStartInner)
            let cornerStartOuter = point(center: center, radius: outerCenter, angle: a0 + outerOffset)
            arc(radius: r, from: a0 - .pi / 2, to: a0 + outerOffset, around: cornerStartOuter)
        }

        path.addLines(between: points)
        path.closeSubpath()
        return path
    }
}
