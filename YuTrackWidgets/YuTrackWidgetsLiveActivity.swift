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
    }

    var title: String
}

struct ShoppingLiveActivityItem: Codable, Hashable, Identifiable {
    var id: UUID
    var itemIDs: [UUID]
    var name: String
    var quantityText: String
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(context.state.activeCount) offen")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.completedCount > 0 {
                        Label("\(context.state.completedCount)", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    ShoppingLiveActivityItemList(items: Array(context.state.nextItems.prefix(3)), showsActions: true)
                        .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "cart.fill")
                    .foregroundStyle(.green)
            } compactTrailing: {
                Text("\(context.state.activeCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
            } minimal: {
                Image(systemName: "cart.fill")
                    .foregroundStyle(.green)
            }
            .widgetURL(ShoppingLiveActivityLink.shoppingURL)
            .keylineTint(.green)
        }
    }
}

private struct ShoppingLiveActivityLockScreenView: View {
    @Environment(\.colorScheme) private var colorScheme

    let context: ActivityViewContext<ShoppingLiveActivityAttributes>

    private var primaryTextColor: Color {
        colorScheme == .light ? .black : .white
    }

    private var secondaryTextColor: Color {
        colorScheme == .light ? .black.opacity(0.65) : .white.opacity(0.7)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !context.state.nextItems.isEmpty || context.state.completedCount > 0 {
                HStack(spacing: 12) {
                    Spacer()
                    
                    if !context.state.nextItems.isEmpty {
                        Label("\(context.state.activeCount)", systemImage: "cart")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(primaryTextColor)
                            .accessibilityLabel("\(context.state.activeCount) offen")
                    }
                    
                    if context.state.completedCount > 0 {
                        Label("\(context.state.completedCount)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                            .accessibilityLabel("\(context.state.completedCount) abgehakt")
                    }
                }
            }

            if context.state.nextItems.isEmpty {
                Text("Alle Artikel sind abgehakt")
                    .font(.subheadline)
                    .foregroundStyle(secondaryTextColor)
            } else {
                ShoppingLiveActivityItemList(
                    items: context.state.nextItems,
                    showsActions: true,
                    primaryTextColor: primaryTextColor,
                    secondaryTextColor: secondaryTextColor
                )
            }

        }
        .padding(16)
    }
}

private struct ShoppingLiveActivityItemList: View {
    let items: [ShoppingLiveActivityItem]
    var showsActions = false
    var primaryTextColor: Color = .primary
    var secondaryTextColor: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(items) { item in
                HStack(spacing: 8) {
                    if showsActions, #available(iOS 17.0, *) {
                        Button(intent: CompleteShoppingLiveActivityItemIntent(itemIDs: item.itemIDs)) {
                            HStack(spacing: 8) {
                                Image(systemName: "circle")
                                    .font(.subheadline.weight(.semibold))

                                Text(item.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(primaryTextColor)
                        .accessibilityLabel("\(item.name) abhaken")
                    } else {
                        Image(systemName: "circle")
                            .font(.caption2)
                            .foregroundStyle(secondaryTextColor)

                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(primaryTextColor)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Text(item.quantityText)
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                        .lineLimit(1)
                }
                .invalidatableContent()
            }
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
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Tomaten", quantityText: "6 Stück"),
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Milch", quantityText: "1 l"),
                ShoppingLiveActivityItem(id: UUID(), itemIDs: [UUID()], name: "Muesli", quantityText: "500 g")
            ],
            completedCount: 2,
            activeCount: 3
        )
    }

    fileprivate static var empty: ShoppingLiveActivityAttributes.ContentState {
        ShoppingLiveActivityAttributes.ContentState(nextItems: [], completedCount: 6, activeCount: 0)
    }
}

#Preview("Einkauf", as: .content, using: ShoppingLiveActivityAttributes.preview) {
    YuTrackWidgetsLiveActivity()
} contentStates: {
    ShoppingLiveActivityAttributes.ContentState.preview
    ShoppingLiveActivityAttributes.ContentState.empty
}
