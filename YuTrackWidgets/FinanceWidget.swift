import SwiftUI
import WidgetKit

struct FinanceWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: YuTrackWidgetSnapshot?
    let configuration: FinanceWidgetConfigurationIntent
}

struct FinanceWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FinanceWidgetEntry {
        FinanceWidgetEntry(date: Date(), snapshot: .placeholder, configuration: FinanceWidgetConfigurationIntent())
    }

    func snapshot(for configuration: FinanceWidgetConfigurationIntent, in context: Context) async -> FinanceWidgetEntry {
        FinanceWidgetEntry(
            date: Date(),
            snapshot: context.isPreview ? .placeholder : YuTrackWidgetSnapshotStore.read(),
            configuration: configuration
        )
    }

    // Der Monat ist der Bezugsrahmen, also endet die Zeitachse am Monatswechsel -- danach zeigte
    // das Widget sonst den Saldo des vergangenen Monats, bis die App zufaellig neu schreibt.
    func timeline(for configuration: FinanceWidgetConfigurationIntent, in context: Context) async -> Timeline<FinanceWidgetEntry> {
        let entry = FinanceWidgetEntry(
            date: Date(),
            snapshot: YuTrackWidgetSnapshotStore.read(),
            configuration: configuration
        )
        return Timeline(entries: [entry], policy: .after(FinanceWidgetRefreshSchedule.nextMonthChange()))
    }
}

enum FinanceWidgetRefreshSchedule {
    static func nextMonthChange(after date: Date = Date()) -> Date {
        let calendar = Calendar.current
        return calendar.dateInterval(of: .month, for: date)?.end ?? date.addingTimeInterval(3600)
    }
}

struct FinanceWidget: Widget {
    let kind = "YuTrackFinanceWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: FinanceWidgetConfigurationIntent.self,
            provider: FinanceWidgetProvider()
        ) { entry in
            Group {
                if entry.snapshot?.requiresPro == true {
                    WidgetProLockedView()
                } else if let finance = entry.snapshot?.finance {
                    FinanceWidgetView(
                        finance: finance,
                        budget: entry.snapshot?.budgetState(forID: entry.configuration.budgetID),
                        accent: entry.snapshot?.accent ?? .orange
                    )
                } else {
                    WidgetEmptyState(symbolName: "eurosign.circle", message: "Öffne YuTrack einmal, dann stehen hier deine Finanzen.")
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(YuTrackWidgetLink.finance)
        }
        .configurationDisplayName("Finanzen")
        .description("Zeigt den Saldo des Monats oder ein Budget.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct FinanceWidgetView: View {
    @Environment(\.widgetFamily) private var family

    let finance: YuTrackWidgetSnapshot.FinanceState
    let budget: YuTrackWidgetSnapshot.FinanceBudgetState?
    let accent: Color

    var body: some View {
        if finance.isLocked {
            FinanceWidgetLockedView()
        } else if let budget {
            FinanceWidgetBudgetView(budget: budget, other: finance.budgets, accent: accent, family: family)
        } else {
            FinanceWidgetBalanceView(finance: finance, accent: accent, family: family)
        }
    }
}

// Die Sperre ist eine Entscheidung des Nutzers, kein Fehler: das Widget sagt, dass es nichts zeigt,
// statt eine leere Flaeche zu sein.
private struct FinanceWidgetLockedView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Finanzen gesperrt", systemImage: "lock.fill")
        case .accessoryCircular:
            Image(systemName: "lock.fill")
                .font(.title3)
        default:
            VStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                Text("Finanzen gesperrt")
                    .font(.headline)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)

                Text("Zum Öffnen tippen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct FinanceWidgetBalanceView: View {
    let finance: YuTrackWidgetSnapshot.FinanceState
    let accent: Color
    let family: WidgetFamily

    private var balanceColor: Color {
        finance.balance >= 0 ? .green : .red
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(FinanceWidgetFormat.amount(finance.balance), systemImage: "eurosign.circle")
                .privacySensitive()

        case .accessoryCircular:
            VStack(spacing: 0) {
                Image(systemName: "eurosign")
                    .font(.caption2)
                Text(verbatim: FinanceWidgetFormat.compact(finance.balance))
                    .font(.headline)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .privacySensitive()

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Saldo diesen Monat")
                    .font(.caption)
                Text(verbatim: FinanceWidgetFormat.amount(finance.balance))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()
            }

        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                balanceBlock
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(finance.budgets.prefix(3)) { budget in
                        FinanceWidgetBudgetBar(budget: budget, accent: accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .privacySensitive()
            }

        default:
            balanceBlock
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var balanceBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saldo diesen Monat")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(verbatim: FinanceWidgetFormat.amount(finance.balance))
                .font(.title2.weight(.bold))
                .foregroundStyle(balanceColor)
                .minimumScaleFactor(0.5)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 2) {
                FinanceWidgetAmountRow(title: "Einnahmen", amount: finance.income, color: .green)
                FinanceWidgetAmountRow(title: "Ausgaben", amount: finance.expenses, color: .red)
            }
        }
        .privacySensitive()
    }
}

private struct FinanceWidgetBudgetView: View {
    let budget: YuTrackWidgetSnapshot.FinanceBudgetState
    let other: [YuTrackWidgetSnapshot.FinanceBudgetState]
    let accent: Color
    let family: WidgetFamily

    private var tint: Color {
        budget.isExceeded ? .red : accent
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label {
                Text(verbatim: "\(budget.name): \(FinanceWidgetFormat.amount(max(budget.limit - budget.spent, 0)))")
            } icon: {
                Image(systemName: "gauge.with.dots.needle.bottom.50percent")
            }
            .privacySensitive()

        case .accessoryCircular:
            Gauge(value: budget.fraction) {
                Image(systemName: "eurosign")
            } currentValueLabel: {
                Text(verbatim: FinanceWidgetFormat.percent(budget.fraction))
                    .minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircular)
            .privacySensitive()

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: budget.name)
                    .font(.caption)
                    .lineLimit(1)

                Text(verbatim: FinanceWidgetFormat.spentOfLimit(budget))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()

                Gauge(value: budget.fraction) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            }

        case .systemMedium:
            VStack(alignment: .leading, spacing: 10) {
                FinanceWidgetBudgetBar(budget: budget, accent: accent, isProminent: true)

                ForEach(other.filter { $0.id != budget.id }.prefix(2)) { entry in
                    FinanceWidgetBudgetBar(budget: entry, accent: accent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .privacySensitive()

        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: budget.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(verbatim: FinanceWidgetFormat.amount(budget.spent))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(budget.isExceeded ? .red : .primary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)

                Text(verbatim: FinanceWidgetFormat.ofLimit(budget))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                ProgressView(value: budget.fraction)
                    .tint(tint)

                Text(verbatim: budget.periodTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .privacySensitive()
        }
    }
}

private struct FinanceWidgetBudgetBar: View {
    let budget: YuTrackWidgetSnapshot.FinanceBudgetState
    let accent: Color
    var isProminent: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(verbatim: budget.name)
                    .font(isProminent ? .subheadline.weight(.semibold) : .caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Text(verbatim: FinanceWidgetFormat.spentOfLimit(budget))
                    .font(.caption2)
                    .foregroundStyle(budget.isExceeded ? .red : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            ProgressView(value: budget.fraction)
                .tint(budget.isExceeded ? .red : accent)
        }
    }
}

private struct FinanceWidgetAmountRow: View {
    let title: LocalizedStringKey
    let amount: Double
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(verbatim: FinanceWidgetFormat.amount(amount))
                .font(.caption2.weight(.medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

enum FinanceWidgetFormat {
    static func amount(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").precision(.fractionLength(0)))
    }

    // Auf dem Sperrbildschirm ist kaum Platz: dort steht der Betrag ohne Waehrung und ab tausend
    // gekuerzt, sonst passt er nicht in den Kreis.
    static func compact(_ value: Double) -> String {
        abs(value) >= 1000
            ? String(format: "%.1fk", value / 1000)
            : String(format: "%.0f", value)
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    static func spentOfLimit(_ budget: YuTrackWidgetSnapshot.FinanceBudgetState) -> String {
        "\(amount(budget.spent)) / \(amount(budget.limit))"
    }

    static func ofLimit(_ budget: YuTrackWidgetSnapshot.FinanceBudgetState) -> String {
        String(format: String(localized: "von %@"), amount(budget.limit))
    }
}
