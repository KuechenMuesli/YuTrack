import SwiftUI
import WidgetKit

struct WidgetEmptyState: View {
    let symbolName: String
    let message: LocalizedStringKey

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Kein Fehler und keine Sperre des Nutzers, sondern eine fehlende Berechtigung. Das Widget sagt
// das und fuehrt in die App -- eine leere Flaeche sieht wie ein Defekt aus.
//
// Die Accessory-Familien bekommen ihre eigene Fassung: auf dem Sperrbildschirm faerbt das System
// vibrant ein, und mehr als ein Symbol mit einem kurzen Wort passt dort ohnehin nicht.
struct WidgetProLockedView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("YuTrack Pro", systemImage: "lock.fill")
        case .accessoryCircular:
            Image(systemName: "lock.fill")
                .font(.title3)
        default:
            VStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                Text("YuTrack Pro")
                    .font(.headline)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)

                Text("Zum Ansehen tippen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
