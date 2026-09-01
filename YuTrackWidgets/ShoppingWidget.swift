import AppIntents
import SwiftUI
import WidgetKit

struct ShoppingWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: YuTrackWidgetSnapshot?
    let listID: UUID?
}

struct ShoppingWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShoppingWidgetEntry {
        ShoppingWidgetEntry(date: Date(), snapshot: .placeholder, listID: nil)
    }

    func snapshot(for configuration: ShoppingWidgetConfigurationIntent, in context: Context) async -> ShoppingWidgetEntry {
        ShoppingWidgetEntry(
            date: Date(),
            snapshot: context.isPreview ? .placeholder : YuTrackWidgetSnapshotStore.read(),
            listID: configuration.listID
        )
    }

    func timeline(for configuration: ShoppingWidgetConfigurationIntent, in context: Context) async -> Timeline<ShoppingWidgetEntry> {
        let entry = ShoppingWidgetEntry(
            date: Date(),
            snapshot: YuTrackWidgetSnapshotStore.read(),
            listID: configuration.listID
        )
        return Timeline(entries: [entry], policy: .after(WidgetRefreshSchedule.nextDayChange()))
    }
}

struct ShoppingWidget: Widget {
    let kind = "YuTrackShoppingWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: ShoppingWidgetConfigurationIntent.self,
            provider: ShoppingWidgetProvider()
        ) { entry in
            Group {
                if let snapshot = entry.snapshot {
                    ShoppingWidgetView(state: snapshot.shoppingState(forListID: entry.listID), accent: snapshot.accent)
                } else {
                    WidgetEmptyState(symbolName: "cart", message: "Öffne YuTrack einmal, dann steht hier deine Liste.")
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(YuTrackWidgetLink.shopping(listID: entry.listID))
        }
        .configurationDisplayName("Einkaufsliste")
        .description("Zeigt die offenen Artikel einer Liste – wahlweise der zuletzt benutzten.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ShoppingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: YuTrackWidgetSnapshot.ShoppingState
    let accent: Color

    private var visibleEntryCount: Int {
        switch family {
        case .systemSmall: return 3
        case .systemLarge: return 8
        default: return 4
        }
    }

    private var visibleEntries: [YuTrackWidgetSnapshot.ShoppingEntry] {
        Array(state.entries.prefix(visibleEntryCount))
    }

    private var hiddenCount: Int {
        max(state.openCount - visibleEntries.count, 0)
    }

    private var headerFont: Font {
        family == .systemSmall ? .subheadline : .headline
    }

    private var rowFont: Font {
        switch family {
        case .systemSmall: return .footnote
        case .systemLarge: return .body
        default: return .subheadline
        }
    }

    private var detailFont: Font {
        family == .systemSmall ? .caption2 : .footnote
    }

    private var rowSpacing: CGFloat {
        switch family {
        case .systemSmall: return 4
        case .systemLarge: return 9
        default: return 6
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 10) {
                ShoppingWidgetHeader(
                    listName: state.listName,
                    openCount: state.openCount,
                    completedCount: state.completedCount,
                    accent: accent,
                    titleFont: headerFont,
                    detailFont: detailFont,
                    showsListName: family != .systemSmall
                )

                if visibleEntries.isEmpty {
                    Text("Alles erledigt")
                        .font(rowFont)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: rowSpacing) {
                        ForEach(visibleEntries) { entry in
                            ShoppingWidgetRow(
                                entry: entry,
                                accent: accent,
                                nameFont: rowFont,
                                detailFont: detailFont
                            )
                        }

                        if hiddenCount > 0 {
                            Text("+ \(hiddenCount) weitere")
                                .font(detailFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }

            if family != .systemSmall {
                ShoppingQuickActionColumn(accent: accent, listID: state.listID, isCompact: family != .systemLarge)
            }
        }
    }
}

private struct ShoppingQuickActionColumn: View {
    let accent: Color
    let listID: UUID?
    let isCompact: Bool

    var body: some View {
        VStack(spacing: 8) {
            ShoppingQuickActionButton(
                url: YuTrackWidgetLink.startShopping(listID: listID),
                symbolName: "cart.fill",
                title: "Einkaufen",
                accent: accent,
                isCompact: isCompact,
                isProminent: true
            )

            ShoppingQuickActionButton(
                url: YuTrackWidgetLink.addItem(listID: listID),
                symbolName: "plus",
                title: "Artikel",
                accent: accent,
                isCompact: isCompact,
                isProminent: false
            )

            if !isCompact {
                Spacer(minLength: 0)
            }
        }
        .frame(width: isCompact ? 64 : 78)
    }
}

private struct ShoppingQuickActionButton: View {
    let url: URL
    let symbolName: String
    let title: LocalizedStringKey
    let accent: Color
    let isCompact: Bool
    let isProminent: Bool

    var body: some View {
        Link(destination: url) {
            VStack(spacing: 3) {
                Image(systemName: symbolName)
                    .font(.system(size: isCompact ? 15 : 18, weight: .semibold))

                Text(title)
                    .font(isCompact ? .caption2 : .caption)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(accent))
            .frame(maxWidth: .infinity)
            .padding(.vertical, isCompact ? 8 : 11)
            .background(
                isProminent ? AnyShapeStyle(accent) : AnyShapeStyle(accent.opacity(0.15)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
    }
}

private struct ShoppingWidgetHeader: View {
    let listName: String
    let openCount: Int
    let completedCount: Int
    let accent: Color
    let titleFont: Font
    let detailFont: Font
    let showsListName: Bool

    private var totalCount: Int {
        openCount + completedCount
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "cart.fill")
                .font(detailFont)
                .foregroundStyle(accent)

            Text(openCount == 0 ? String(localized: "Alles erledigt") : String(localized: "\(openCount) offen"))
                .font(titleFont.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if showsListName {
                Text(listName)
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if totalCount > 0 && completedCount > 0 {
                Text(verbatim: "\(completedCount)/\(totalCount)")
                    .font(detailFont)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShoppingWidgetRow: View {
    let entry: YuTrackWidgetSnapshot.ShoppingEntry
    let accent: Color
    let nameFont: Font
    let detailFont: Font

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle")
                .font(detailFont)
                .foregroundStyle(accent.opacity(0.7))

            Text(entry.name)
                .font(nameFont)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !entry.isQuantityOne {
                Text(entry.quantityText)
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

#Preview(as: .systemMedium) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder, listID: nil)
}

#Preview(as: .systemLarge) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder, listID: nil)
}
