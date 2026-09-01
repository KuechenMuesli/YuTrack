import SwiftUI
import WidgetKit

struct ShoppingWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: YuTrackWidgetSnapshot?
}

struct ShoppingWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShoppingWidgetEntry {
        ShoppingWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (ShoppingWidgetEntry) -> Void) {
        let snapshot = context.isPreview ? .placeholder : YuTrackWidgetSnapshotStore.read()
        completion(ShoppingWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShoppingWidgetEntry>) -> Void) {
        let entry = ShoppingWidgetEntry(date: Date(), snapshot: YuTrackWidgetSnapshotStore.read())
        completion(Timeline(entries: [entry], policy: .after(WidgetRefreshSchedule.nextDayChange())))
    }
}

struct ShoppingWidget: Widget {
    let kind = "YuTrackShoppingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ShoppingWidgetProvider()) { entry in
            Group {
                if let snapshot = entry.snapshot {
                    ShoppingWidgetView(snapshot: snapshot)
                } else {
                    WidgetEmptyState(symbolName: "cart", message: "Öffne YuTrack einmal, dann steht hier deine Liste.")
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(YuTrackWidgetLink.shopping)
        }
        .configurationDisplayName("Einkaufsliste")
        .description("Zeigt die offenen Artikel der zuletzt benutzten Liste.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ShoppingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: YuTrackWidgetSnapshot

    private var visibleEntryCount: Int {
        switch family {
        case .systemSmall: return 3
        case .systemLarge: return 9
        default: return 4
        }
    }

    private var visibleEntries: [YuTrackWidgetSnapshot.ShoppingEntry] {
        Array(snapshot.shopping.entries.prefix(visibleEntryCount))
    }

    private var hiddenCount: Int {
        max(snapshot.shopping.openCount - visibleEntries.count, 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShoppingWidgetHeader(
                listName: snapshot.shopping.listName,
                openCount: snapshot.shopping.openCount,
                completedCount: snapshot.shopping.completedCount,
                accent: snapshot.accent,
                showsListName: family != .systemSmall
            )

            if visibleEntries.isEmpty {
                Text("Alles erledigt")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: family == .systemSmall ? 3 : 5) {
                    ForEach(visibleEntries) { entry in
                        ShoppingWidgetRow(entry: entry, accent: snapshot.accent, isCompact: family == .systemSmall)
                    }

                    if hiddenCount > 0 {
                        Text("+ \(hiddenCount) weitere")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

private struct ShoppingWidgetHeader: View {
    let listName: String
    let openCount: Int
    let completedCount: Int
    let accent: Color
    let showsListName: Bool

    private var totalCount: Int {
        openCount + completedCount
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "cart.fill")
                .font(.caption2)
                .foregroundStyle(accent)

            Text(openCount == 0 ? String(localized: "Alles erledigt") : String(localized: "\(openCount) offen"))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if showsListName {
                Text(listName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if totalCount > 0 && completedCount > 0 {
                Text(verbatim: "\(completedCount)/\(totalCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShoppingWidgetRow: View {
    let entry: YuTrackWidgetSnapshot.ShoppingEntry
    let accent: Color
    let isCompact: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle")
                .font(.system(size: isCompact ? 9 : 11))
                .foregroundStyle(accent.opacity(0.7))

            Text(entry.name)
                .font(isCompact ? .caption2 : .caption)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !entry.isQuantityOne {
                Text(entry.quantityText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

#Preview(as: .systemSmall) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder)
}

#Preview(as: .systemLarge) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder)
}
