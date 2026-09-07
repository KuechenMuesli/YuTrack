//
//  YuTrackWidgetsLiveActivity.swift
//  YuTrackWidgets
//
//  Created by Paul Simon on 06.06.26.
//

import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct ShoppingLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var nextItems: [ShoppingLiveActivityItem]
        var completedCount: Int
        var activeCount: Int
        var themeID: String?

        var accent: Color {
            ShoppingLiveActivityTheme(rawValue: themeID ?? "")?.primaryAccent ?? ShoppingLiveActivityTheme.standard.primaryAccent
        }
    }

    var title: String
}

enum ShoppingLiveActivityTheme: String {
    case standard = "Standard"
    case monochrome = "Schwarz/Weiß"
    case lavender = "Lavendel"

    var primaryAccent: Color {
        switch self {
        case .standard: return .orange
        case .monochrome: return .primary
        case .lavender: return .purple
        }
    }
}

struct ShoppingLiveActivityItem: Codable, Hashable, Identifiable {
    var id: UUID
    var itemIDs: [UUID]
    var name: String
    var quantityText: String
    var isQuantityOne: Bool
}

@available(iOS 17.0, *)
struct CompleteShoppingLiveActivityItemIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Artikel abhaken"
    static var description = IntentDescription("Hakt einen Artikel auf der Einkaufsliste ab.")

    @Parameter(title: "Artikel-IDs")
    var itemIDsText: String

    init() {}

    init(itemIDs: [UUID]) {
        self.itemIDsText = itemIDs.map(\.uuidString).joined(separator: ",")
    }

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct YuTrackWidgetsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShoppingLiveActivityAttributes.self) { context in
            ShoppingLiveActivityLockScreenView(context: context)
                .activityBackgroundTint(Color(.systemBackground))
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(ShoppingLiveActivityLink.shoppingURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "cart.fill")
                        .font(.title3)
                        .foregroundStyle(context.state.accent)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    ShoppingLiveActivityCountBadge(
                        count: context.state.activeCount,
                        accent: context.state.accent
                    )
                }

                DynamicIslandExpandedRegion(.bottom) {
                    ShoppingLiveActivityExpandedContent(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "cart.fill")
                    .foregroundStyle(context.state.accent)
            } compactTrailing: {
                Text("\(context.state.activeCount)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(context.state.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            } minimal: {
                Image(systemName: "cart.fill")
                    .foregroundStyle(context.state.accent)
            }
            .widgetURL(ShoppingLiveActivityLink.shoppingURL)
            .keylineTint(context.state.accent)
        }
    }
}

private struct ShoppingLiveActivityCountBadge: View {
    let count: Int
    let accent: Color

    var body: some View {
        Text("\(count)")
            .font(.title3.bold())
            .monospacedDigit()
            .foregroundStyle(accent)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(accent.opacity(0.15), in: Capsule())
    }
}

private struct ShoppingLiveActivityExpandedContent: View {
    let state: ShoppingLiveActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShoppingLiveActivityProgressView(
                activeCount: state.activeCount,
                completedCount: state.completedCount,
                accent: state.accent
            )

            if state.nextItems.isEmpty {
                Text("Alle Artikel sind abgehakt")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ShoppingLiveActivityItemList(
                    items: Array(state.nextItems.prefix(3)),
                    accent: state.accent
                )
            }
        }
        .padding(.top, 4)
    }
}

private struct ShoppingLiveActivityLockScreenView: View {
    let context: ActivityViewContext<ShoppingLiveActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ShoppingLiveActivityProgressView(
                activeCount: context.state.activeCount,
                completedCount: context.state.completedCount,
                accent: context.state.accent,
                style: .lockScreen
            )

            if context.state.nextItems.isEmpty {
                Text("Alle Artikel sind abgehakt")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ShoppingLiveActivityItemList(
                    items: context.state.nextItems,
                    accent: context.state.accent
                )
            }
        }
        .padding(16)
    }
}

private enum ShoppingLiveActivityProgressStyle {
    case lockScreen
    case compact

    var symbolFont: Font {
        switch self {
        case .lockScreen: return .subheadline
        case .compact: return .caption2
        }
    }

    var headlineFont: Font {
        switch self {
        case .lockScreen: return .title3.weight(.bold)
        case .compact: return .caption.weight(.semibold)
        }
    }

    var detailFont: Font {
        switch self {
        case .lockScreen: return .footnote
        case .compact: return .caption2
        }
    }

    var percentFont: Font {
        switch self {
        case .lockScreen: return .subheadline.weight(.semibold)
        case .compact: return .caption2.weight(.semibold)
        }
    }

    var barHeight: CGFloat {
        switch self {
        case .lockScreen: return 5
        case .compact: return 3
        }
    }

    var spacing: CGFloat {
        switch self {
        case .lockScreen: return 7
        case .compact: return 5
        }
    }
}

private struct ShoppingLiveActivityProgressView: View {
    let activeCount: Int
    let completedCount: Int
    let accent: Color
    var style: ShoppingLiveActivityProgressStyle = .compact

    private var totalCount: Int {
        activeCount + completedCount
    }

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    private var progressPercent: Int {
        Int((progress * 100).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style.spacing) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "cart.fill")
                    .font(style.symbolFont)
                    .foregroundStyle(accent)

                Text(activeCount == 0 ? "Alles erledigt" : "\(activeCount) offen")
                    .font(style.headlineFont)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text("\(completedCount)/\(totalCount) erledigt")
                    .font(style.detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 6)

                Text("\(progressPercent) %")
                    .font(style.percentFont)
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.secondary.opacity(0.18))
                    Capsule()
                        .fill(accent)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: style.barHeight)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(completedCount) von \(totalCount) Artikeln erledigt, \(activeCount) offen")
    }
}

private struct ShoppingLiveActivityItemList: View {
    let items: [ShoppingLiveActivityItem]
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(items) { item in
                ShoppingLiveActivityItemRow(item: item, accent: accent)
            }
        }
    }
}

private struct ShoppingLiveActivityItemRow: View {
    let item: ShoppingLiveActivityItem
    let accent: Color

    var body: some View {
        HStack(spacing: 10) {
            if #available(iOS 17.0, *) {
                Button(intent: CompleteShoppingLiveActivityItemIntent(itemIDs: item.itemIDs)) {
                    label
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.name) abhaken")
            } else {
                label
            }

            Spacer(minLength: 8)

            quantity
        }
        .invalidatableContent()
    }

    private var label: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text(item.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var quantity: some View {
        if item.isQuantityOne {
            Text(item.quantityText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Text(item.quantityText)
                .font(.caption.bold())
                .foregroundStyle(accent)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(accent.opacity(0.15), in: Capsule())
        }
    }
}

private enum ShoppingLiveActivityLink {
    static let shoppingURL = URL(string: "yutrack://shopping")!
}

extension ShoppingLiveActivityAttributes {
    fileprivate static var preview: ShoppingLiveActivityAttributes {
        ShoppingLiveActivityAttributes(title: "Einkauf")
    }
}

extension ShoppingLiveActivityAttributes.ContentState {
    fileprivate static var preview: ShoppingLiveActivityAttributes.ContentState {
        ShoppingLiveActivityAttributes.ContentState(
            nextItems: [
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Tomaten", quantityText: "6 Stück", isQuantityOne: false),
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Milch", quantityText: "1 l", isQuantityOne: true),
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Muesli", quantityText: "500 g", isQuantityOne: false)
            ],
            completedCount: 2,
            activeCount: 3,
            themeID: ShoppingLiveActivityTheme.standard.rawValue
        )
    }

    fileprivate static var manyOpen: ShoppingLiveActivityAttributes.ContentState {
        ShoppingLiveActivityAttributes.ContentState(
            nextItems: [
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Kartoffeln", quantityText: "2,5 kg", isQuantityOne: false)
            ],
            completedCount: 7,
            activeCount: 24,
            themeID: ShoppingLiveActivityTheme.lavender.rawValue
        )
    }

    fileprivate static var empty: ShoppingLiveActivityAttributes.ContentState {
        ShoppingLiveActivityAttributes.ContentState(nextItems: [], completedCount: 6, activeCount: 0, themeID: nil)
    }
}

#Preview("Einkauf", as: .content, using: ShoppingLiveActivityAttributes.preview) {
    YuTrackWidgetsLiveActivity()
} contentStates: {
    ShoppingLiveActivityAttributes.ContentState.preview
    ShoppingLiveActivityAttributes.ContentState.manyOpen
    ShoppingLiveActivityAttributes.ContentState.empty
}
