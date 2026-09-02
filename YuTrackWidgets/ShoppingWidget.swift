import AppIntents
import SwiftUI
import WidgetKit

struct ShoppingWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: YuTrackWidgetSnapshot?
    let listID: UUID?
    let action: ShoppingWidgetAction
}

struct ShoppingWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShoppingWidgetEntry {
        ShoppingWidgetEntry(date: Date(), snapshot: .placeholder, listID: nil, action: .startShopping)
    }

    func snapshot(for configuration: ShoppingWidgetConfigurationIntent, in context: Context) async -> ShoppingWidgetEntry {
        ShoppingWidgetEntry(
            date: Date(),
            snapshot: context.isPreview ? .placeholder : YuTrackWidgetSnapshotStore.read(),
            listID: configuration.listID,
            action: configuration.action
        )
    }

    func timeline(for configuration: ShoppingWidgetConfigurationIntent, in context: Context) async -> Timeline<ShoppingWidgetEntry> {
        let entry = ShoppingWidgetEntry(
            date: Date(),
            snapshot: YuTrackWidgetSnapshotStore.read(),
            listID: configuration.listID,
            action: configuration.action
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
            ShoppingWidgetContent(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Einkaufsliste")
        .description("Zeigt die offenen Artikel einer Liste – wahlweise der zuletzt benutzten.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct ShoppingWidgetContent: View {
    @Environment(\.widgetFamily) private var family
    let entry: ShoppingWidgetEntry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                ShoppingWidgetView(
                    state: snapshot.shoppingState(forListID: entry.listID),
                    accent: snapshot.accent,
                    action: entry.action
                )
            } else {
                WidgetEmptyState(symbolName: "cart", message: "Öffne YuTrack einmal, dann steht hier deine Liste.")
            }
        }
        .widgetURL(ShoppingWidgetTapTarget.url(family: family, action: entry.action, listID: entry.listID))
    }
}

enum ShoppingWidgetTapTarget {
    // Wo nur eine Aktion Platz hat, ist der Tap genau die Aktion, die der Knopf zeigt. Wo beide
    // Knoepfe stehen (medium, large), oeffnet der Tap daneben nur die Liste.
    static func showsSingleAction(_ family: WidgetFamily) -> Bool {
        family == .systemSmall || family == .accessoryRectangular
    }

    static func url(family: WidgetFamily, action: ShoppingWidgetAction, listID: UUID?) -> URL {
        showsSingleAction(family) ? action.url(listID: listID) : YuTrackWidgetLink.shopping(listID: listID)
    }
}

private struct ShoppingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: YuTrackWidgetSnapshot.ShoppingState
    let accent: Color
    let action: ShoppingWidgetAction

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
        switch family {
        case .accessoryInline:
            Label(
                state.openCount == 0
                    ? String(localized: "Alles erledigt")
                    : String(localized: "\(state.openCount) offen"),
                systemImage: "cart.fill"
            )

        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()

                VStack(spacing: 0) {
                    Image(systemName: "cart.fill")
                        .font(.caption2)

                    Text(verbatim: "\(state.openCount)")
                        .font(.title3.weight(.semibold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            }

        case .accessoryRectangular:
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Image(systemName: "cart.fill")
                            .font(.caption2)

                        Text(
                            state.openCount == 0
                                ? String(localized: "Alles erledigt")
                                : String(localized: "\(state.openCount) offen")
                        )
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)

                        Text(state.listName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    ForEach(state.entries.prefix(3)) { entry in
                        HStack(spacing: 4) {
                            Text(entry.name)
                                .font(.caption2)
                                .lineLimit(1)

                            if !entry.isQuantityOne {
                                Text(entry.quantityText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Button(intent: OpenURLIntent(action.url(listID: state.listID))) {
                    Image(systemName: action.symbolName)
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .background(.tertiary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

        default:
            systemBody
        }
    }

    private var systemBody: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 10) {
                ShoppingWidgetHeader(
                    listName: state.listName,
                    openCount: state.openCount,
                    completedCount: state.completedCount,
                    accent: accent,
                    titleFont: headerFont,
                    detailFont: detailFont,
                    showsListName: family != .systemSmall,
                    actionSymbol: family == .systemSmall ? action.symbolName : nil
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

    private var width: CGFloat { isCompact ? 74 : 84 }

    var body: some View {
        VStack(spacing: 0) {
            ShoppingQuickActionButton(
                url: YuTrackWidgetLink.startShopping(listID: listID),
                symbolName: "cart.fill",
                title: "Einkaufen",
                accent: accent,
                isPrimary: true,
                isCompact: isCompact
            )

            Rectangle()
                .fill(.primary.opacity(0.12))
                .frame(height: 1)
                .padding(.horizontal, 12)

            ShoppingQuickActionButton(
                url: YuTrackWidgetLink.addItem(listID: listID),
                symbolName: "plus",
                title: "Artikel",
                accent: accent,
                isPrimary: false,
                isCompact: isCompact
            )
        }
        .frame(width: width)
        .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.18), lineWidth: 1)
        }
    }
}

private struct ShoppingQuickActionButton: View {
    let url: URL
    let symbolName: String
    let title: LocalizedStringKey
    let accent: Color
    let isPrimary: Bool
    let isCompact: Bool

    private var glyphSize: CGFloat { isCompact ? 24 : 32 }

    var body: some View {
        Link(destination: url) {
            VStack(spacing: isCompact ? 4 : 5) {
                ZStack {
                    if isPrimary {
                        Circle()
                            .fill(accent)
                            .frame(width: glyphSize, height: glyphSize)
                    }

                    Image(systemName: symbolName)
                        .font(.system(size: isCompact ? 12 : 15, weight: .bold))
                        .foregroundStyle(isPrimary ? AnyShapeStyle(.white) : AnyShapeStyle(accent))
                }
                .frame(height: glyphSize)

                Text(title)
                    .font(isCompact ? .caption2 : .caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, isCompact ? 7 : 13)
            .contentShape(Rectangle())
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
    let actionSymbol: String?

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

            if let actionSymbol {
                Image(systemName: actionSymbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(accent, in: Circle())
            } else if totalCount > 0 && completedCount > 0 {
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
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder, listID: nil, action: .startShopping)
}

#Preview(as: .systemLarge) {
    ShoppingWidget()
} timeline: {
    ShoppingWidgetEntry(date: .now, snapshot: .placeholder, listID: nil, action: .startShopping)
}
