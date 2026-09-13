import Foundation

// Der Bestand des Servers je Art von Datensatz, gehalten zwischen zwei Takten. Der Takt holte
// alle acht Sekunden jede Tabelle ganz -- bei ein paar tausend Gewichten ein paar hundert
// Kilobyte je Takt, samt Zerlegen der Antwort, fast immer fuer nichts. Jetzt fragt er zuerst mit
// einer Sonde nach: nur Kennung und Zeitstempel der Zeilen ab dem juengsten bekannten Stand. Kommt
// dieselbe Handvoll zurueck wie beim letzten Mal, hat sich dort nichts getan, und die gehaltenen
// Zeilen gelten weiter.
//
// **Die Sonde fragt ab dem Zeitstempel einschliesslich** (`gte`), nicht danach. Der Server
// rechnet in Mikrosekunden, die App liest Millisekunden -- "danach" traefe die juengste Zeile
// einmal ja, einmal nein, je nachdem, wo ihre Mikrosekunden liegen. Einschliesslich kommen
// genau die Zeilen der juengsten Millisekunde zurueck, und die kennt die App vom letzten Holen.
// Wird eine davon erneut geaendert, wandert ihr Zeitstempel nach vorn, und die Menge passt nicht
// mehr. Was der Server hart loescht, sieht die Sonde nicht -- geloescht wird hier aber ohnehin
// nur mit Grabstein.
@MainActor
final class RemoteReplica<Row: RemoteRecord> {
    private var rows: [Row]?
    private var cursor: Date?
    private var newest: Set<RemoteRowStamp> = []

    func rows(
        probe: (Date) async throws -> [RemoteRowStamp],
        fetch: () async throws -> [Row]
    ) async throws -> [Row] {
        if let rows, let cursor {
            let stamps = Set(try await probe(cursor))
            if stamps == newest {
                return rows
            }
        }

        let fresh = try await fetch()
        let latest = fresh.map(\.updatedAt).max()
        rows = fresh
        cursor = latest
        newest = Set(
            fresh
                .filter { $0.updatedAt == latest }
                .map { RemoteRowStamp(id: $0.id, updatedAt: $0.updatedAt) }
        )
        return fresh
    }

    func forget() {
        rows = nil
        cursor = nil
        newest = []
    }
}
