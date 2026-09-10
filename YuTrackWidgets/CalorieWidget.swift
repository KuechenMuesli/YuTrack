import SwiftUI
import WidgetKit

struct CalorieWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: YuTrackWidgetSnapshot?
}

struct CalorieWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalorieWidgetEntry {
        CalorieWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (CalorieWidgetEntry) -> Void) {
        let snapshot = context.isPreview ? .placeholder : YuTrackWidgetSnapshotStore.read()
        completion(CalorieWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalorieWidgetEntry>) -> Void) {
        let entry = CalorieWidgetEntry(date: Date(), snapshot: YuTrackWidgetSnapshotStore.read())
        completion(Timeline(entries: [entry], policy: .after(WidgetRefreshSchedule.nextDayChange())))
    }
}

enum WidgetRefreshSchedule {
    static func nextDayChange(after date: Date = Date()) -> Date {
        let calendar = Calendar.current
        let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
        return nextDay ?? date.addingTimeInterval(3600)
    }
}

struct CalorieWidget: Widget {
    let kind = "YuTrackCalorieWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalorieWidgetProvider()) { entry in
            Group {
                if entry.snapshot?.requiresPro == true {
                    WidgetProLockedView()
                } else if let snapshot = entry.snapshot {
                    CalorieWidgetView(snapshot: snapshot)
                } else {
                    WidgetEmptyState(symbolName: "flame", message: "Öffne YuTrack einmal, dann stehen hier deine Kalorien.")
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(YuTrackWidgetLink.calories)
        }
        .configurationDisplayName("Kalorien")
        .description("Zeigt Kalorien und Makros für heute.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct CalorieWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: YuTrackWidgetSnapshot

    private var consumed: Int {
        snapshot.caloriesAreFromToday ? snapshot.calories.consumed : 0
    }

    private var remaining: Int {
        snapshot.calories.goal - consumed
    }

    private var progress: Double {
        guard snapshot.calories.goal > 0 else { return 0 }
        return min(Double(consumed) / Double(snapshot.calories.goal), 1)
    }

    private var macroLine: String {
        guard snapshot.caloriesAreFromToday else { return "P 0 · F 0 · K 0" }
        let protein = Int(snapshot.calories.protein.rounded())
        let fat = Int(snapshot.calories.fat.rounded())
        let carbohydrates = Int(snapshot.calories.carbohydrates.rounded())
        return "P \(protein) · F \(fat) · K \(carbohydrates)"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(
                remaining >= 0
                    ? String(format: String(localized: "%lld kcal übrig"), remaining)
                    : String(format: String(localized: "%lld kcal drüber"), abs(remaining)),
                systemImage: "flame.fill"
            )

        case .accessoryCircular:
            Gauge(value: progress) {
                Image(systemName: "flame.fill")
            } currentValueLabel: {
                Text(verbatim: "\(abs(remaining))")
                    .minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircular)

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(consumed) / \(snapshot.calories.goal) kcal")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Gauge(value: progress) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)

                Text(verbatim: macroLine)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

        case .systemMedium:
            HStack(spacing: 16) {
                ring
                    .frame(width: 104, height: 104)

                VStack(alignment: .leading, spacing: 10) {
                    MacroBar(
                        title: "Protein",
                        value: snapshot.caloriesAreFromToday ? snapshot.calories.protein : 0,
                        goal: snapshot.calories.proteinGoal,
                        color: .blue
                    )
                    MacroBar(
                        title: "Fett",
                        value: snapshot.caloriesAreFromToday ? snapshot.calories.fat : 0,
                        goal: snapshot.calories.fatGoal,
                        color: .pink
                    )
                    MacroBar(
                        title: "Kohlenhydrate",
                        value: snapshot.caloriesAreFromToday ? snapshot.calories.carbohydrates : 0,
                        goal: snapshot.calories.carbohydrateGoal,
                        color: .green
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            ring
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 11)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(snapshot.accent, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                .rotationEffect(.degrees(-90))

            VStack(spacing: 1) {
                Text(remaining >= 0 ? "\(remaining)" : "\(abs(remaining))")
                    .font(.title.weight(.bold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)

                Text(remaining >= 0 ? "kcal übrig" : "kcal drüber")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
        }
    }
}

private struct MacroBar: View {
    let title: LocalizedStringKey
    let value: Double
    let goal: Double
    let color: Color

    private var progress: Double {
        guard goal > 0 else { return 0 }
        return min(value / goal, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Text(verbatim: "\(Int(value.rounded()))/\(Int(goal.rounded())) g")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 6)
        }
    }
}

#Preview(as: .systemSmall) {
    CalorieWidget()
} timeline: {
    CalorieWidgetEntry(date: .now, snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    CalorieWidget()
} timeline: {
    CalorieWidgetEntry(date: .now, snapshot: .placeholder)
}
