import Foundation

// Zwei Messgeraete fuer Haenger, beide nur im Debug-Build: was den Hauptthread wie lange
// aufhaelt, steht sonst nirgends -- ein Ruckler ist zu sehen, aber nicht zu lesen.

// Ein Zeitgeber im Hintergrund klopft alle 50 ms auf dem Hauptthread an. Kommt die Antwort
// deutlich spaeter, hat dort etwas so lange gearbeitet -- und die Dauer steht im Log.
nonisolated enum MainThreadHangWatch {
    static let threshold: TimeInterval = 0.15

    static func start() {
        #if DEBUG
        let queue = DispatchQueue(label: "yutrack.hangwatch", qos: .utility)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: .milliseconds(50))
        timer.setEventHandler {
            let sent = ContinuousClock.now
            DispatchQueue.main.async {
                let waited = sent.duration(to: .now)
                if waited > .milliseconds(Int(threshold * 1000)) {
                    let milliseconds = Int(waited / .milliseconds(1))
                    print("[YuTrack] Hauptthread hing \(milliseconds) ms\(AppearanceClock.context), zuletzt: \(lastNote)")
                }
            }
        }
        timer.resume()
        retained = timer
        #endif
    }

    nonisolated(unsafe) private static var retained: DispatchSourceTimer?
    nonisolated(unsafe) private static var lastNote = "-"

    // Was der Hauptthread zuletzt angefangen hat. Steht im Haenger-Log: der Schritt, der gerade
    // lief, als es stockte -- oder der davor, wenn es das Zeichnen danach war.
    static func note(_ label: String) {
        #if DEBUG
        lastNote = label
        #endif
    }
}

// Stoppuhr fuer das Erscheinen von Ansichten: `mark` setzt den Nullpunkt (etwa beim
// Tab-Wechsel), `log` meldet, wie viel spaeter ein Baustein erschienen ist.
@MainActor
enum AppearanceClock {
    private static var origin: ContinuousClock.Instant?
    private static var label = ""

    nonisolated(unsafe) private static var lastLabel = ""

    nonisolated static var context: String {
        lastLabel.isEmpty ? "" : " (\(lastLabel))"
    }

    static func mark(_ newLabel: String) {
        #if DEBUG
        origin = .now
        label = newLabel
        lastLabel = newLabel
        print("[YuTrack] Zeit: \(newLabel)")
        #endif
    }

    static func log(_ event: String) {
        #if DEBUG
        guard let origin else { return }
        let milliseconds = Int(origin.duration(to: .now) / .milliseconds(1))
        print("[YuTrack] Zeit: \(event) nach \(milliseconds) ms (\(label))")
        #endif
    }
}
