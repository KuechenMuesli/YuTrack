import CoreGraphics
import Foundation
import SwiftUI

nonisolated struct FinancePDFPalette: Sendable {
    var accent: Color
    var income: Color
    var expense: Color

    static let neutral = FinancePDFPalette(
        accent: Color(red: 0.94, green: 0.55, blue: 0.16),
        income: Color(red: 0.16, green: 0.62, blue: 0.35),
        expense: Color(red: 0.80, green: 0.24, blue: 0.24)
    )
}

nonisolated struct FinancePDFCategoryLine: Sendable {
    let name: String
    let amount: Double
    let share: Double
}

nonisolated struct FinancePDFReport: Sendable {
    let interval: DateInterval
    let filters: [String]
    let transactions: [FinanceExportTransaction]
    let palette: FinancePDFPalette
    let generatedAt: Date

    let income: Double
    let expenses: Double
    let dayCount: Int
    let averageDailyExpenses: Double
    let largestExpense: FinanceExportTransaction?
    let categories: [FinancePDFCategoryLine]
    let periodBuckets: [FinanceBalanceBucket]
    let periodGranularity: FinanceBalanceGranularity
    let hiddenPeriodCount: Int

    var balance: Double { income - expenses }

    var savingsRate: Double? {
        guard income > 0 else { return nil }
        return balance / income
    }

    var showsPeriodChart: Bool { periodBuckets.count > 1 }

    init(
        interval: DateInterval,
        filters: [String],
        transactions: [FinanceExportTransaction],
        palette: FinancePDFPalette = .neutral,
        generatedAt: Date = Date()
    ) {
        self.interval = interval
        self.filters = filters
        self.transactions = transactions
        self.palette = palette
        self.generatedAt = generatedAt

        let days = FinanceDayIndex.days(in: interval)
        var builder = FinanceAggregateBuilder(days: days)
        // Der Bericht kennt nur seinen eigenen Zeitraum; die Erkennung laeuft deshalb ueber genau
        // die Buchungen, die er ausweist, und nicht ueber das Jahresfenster der App.
        let regularTitles = FinanceRecurrenceDetector.regularTitles(
            from: transactions.compactMap { transaction in
                guard transaction.amount < 0, !transaction.isRecurring else { return nil }
                return FinanceRecurrenceSample(
                    normalizedTitle: FinanceCategoryResolver.normalized(transaction.title),
                    dayIndex: FinanceDayIndex.index(for: transaction.date, timeZone: .current)
                )
            }
        )
        for transaction in transactions {
            builder.add(
                amount: transaction.amount,
                date: transaction.date,
                category: transaction.category,
                kind: FinanceRecurrenceDetector.kind(
                    isRecurring: transaction.isRecurring,
                    normalizedTitle: FinanceCategoryResolver.normalized(transaction.title),
                    regularTitles: regularTitles
                )
            )
        }
        let aggregates = builder.finish()

        income = aggregates.income
        expenses = aggregates.expenses
        dayCount = aggregates.dayCount
        averageDailyExpenses = aggregates.averageDailyExpenses
        largestExpense = transactions.min { $0.amount < $1.amount }.flatMap { $0.amount < 0 ? $0 : nil }

        let totalExpenses = aggregates.expenses
        categories = aggregates.categoryTotals
            .compactMap { name, totals -> FinancePDFCategoryLine? in
                guard totals.expenses > 0 else { return nil }
                return FinancePDFCategoryLine(
                    name: name,
                    amount: totals.expenses,
                    share: totalExpenses > 0 ? totals.expenses / totalExpenses : 0
                )
            }
            .sorted { lhs, rhs in
                if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }

        let granularity = FinanceBalanceGranularity.forReportDayCount(days.count)
        let buckets = granularity.buckets(from: aggregates.dailyPoints)
        periodGranularity = granularity
        hiddenPeriodCount = max(0, buckets.count - FinancePDFLayout.maximumBars)
        periodBuckets = Array(buckets.suffix(FinancePDFLayout.maximumBars))
    }
}

nonisolated struct FinancePDFPagePlan: Sendable {
    let range: Range<Int>
    let showsSummary: Bool
    let showsTableHeading: Bool
}

nonisolated enum FinancePDFLayout {
    static let pageSize = CGSize(width: 595.2, height: 841.8)
    static let margin: CGFloat = 40

    static let titleBlockHeight: CGFloat = 54
    static let summaryCardHeight: CGFloat = 58
    static let statsRowHeight: CGFloat = 26
    static let sectionHeadingHeight: CGFloat = 26
    static let chartPlotHeight: CGFloat = 94
    static let chartLabelHeight: CGFloat = 13
    static let categoryRowHeight: CGFloat = 21
    static let filterLineHeight: CGFloat = 14
    static let tableHeaderHeight: CGFloat = 22
    static let transactionRowHeight: CGFloat = 20
    static let footerHeight: CGFloat = 22
    static let blockSpacing: CGFloat = 16
    static let maximumCategoryLines = 7
    static let maximumBars = 36

    /// Darunter wirkt die angefangene Tabelle auf der Übersichtsseite wie ein Stummel.
    static let minimumFirstPageRows = 6

    static var contentWidth: CGFloat { pageSize.width - 2 * margin }
    static var contentHeight: CGFloat { pageSize.height - 2 * margin }

    static func summaryHeight(for report: FinancePDFReport) -> CGFloat {
        var height = titleBlockHeight + blockSpacing + summaryCardHeight + statsRowHeight

        if !report.filters.isEmpty {
            height += blockSpacing + CGFloat(report.filters.count) * filterLineHeight
        }

        if report.showsPeriodChart {
            height += blockSpacing + sectionHeadingHeight + chartPlotHeight + chartLabelHeight
        }

        let categoryCount = min(report.categories.count, maximumCategoryLines)
        if categoryCount > 0 {
            height += blockSpacing + sectionHeadingHeight + CGFloat(categoryCount) * categoryRowHeight
        }

        return height
    }

    static func pages(for report: FinancePDFReport) -> [FinancePDFPagePlan] {
        let usable = contentHeight - footerHeight
        let total = report.transactions.count

        guard total > 0 else {
            return [FinancePDFPagePlan(range: 0..<0, showsSummary: true, showsTableHeading: false)]
        }

        let rowsBesideSummary = rowCount(
            in: usable - summaryHeight(for: report) - blockSpacing - sectionHeadingHeight - tableHeaderHeight
        )
        let rowsWithHeading = rowCount(in: usable - sectionHeadingHeight - tableHeaderHeight)
        let rowsWithoutHeading = rowCount(in: usable - tableHeaderHeight)

        var plans: [FinancePDFPagePlan] = []
        var start = 0
        var headingPlaced = false

        if rowsBesideSummary >= minimumFirstPageRows {
            let end = min(start + rowsBesideSummary, total)
            plans.append(FinancePDFPagePlan(range: start..<end, showsSummary: true, showsTableHeading: true))
            start = end
            headingPlaced = true
        } else {
            plans.append(FinancePDFPagePlan(range: 0..<0, showsSummary: true, showsTableHeading: false))
        }

        while start < total {
            let needsHeading = !headingPlaced
            let end = min(start + (needsHeading ? rowsWithHeading : rowsWithoutHeading), total)
            plans.append(FinancePDFPagePlan(range: start..<end, showsSummary: false, showsTableHeading: needsHeading))
            start = end
            headingPlaced = true
        }

        return plans
    }

    private static func rowCount(in space: CGFloat) -> Int {
        max(Int(space / transactionRowHeight), 1)
    }
}

nonisolated enum FinancePDFFormatter {
    static let locale = Locale.autoupdatingCurrent

    static func currency(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").locale(locale))
    }

    static func roundedCurrency(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").precision(.fractionLength(0)).locale(locale))
    }

    static func share(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
    }

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func range(_ interval: DateInterval) -> String {
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let start = day(interval.start)
        let end = day(max(lastDay, interval.start))
        return start == end ? start : "\(start) – \(end)"
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("ddMMyyyy")
        return formatter
    }()
}

private enum ReportStyle {
    static let ink = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let mutedInk = Color(red: 0.45, green: 0.45, blue: 0.48)
    static let hairline = Color(red: 0.87, green: 0.87, blue: 0.89)
    static let cardFill = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let stripe = Color(red: 0.975, green: 0.975, blue: 0.98)

    static let dateColumn: CGFloat = 68
    static let categoryColumn: CGFloat = 108
    static let amountColumn: CGFloat = 78
    static let columnSpacing: CGFloat = 10
}

struct FinancePDFPage: View {
    let report: FinancePDFReport
    let plan: FinancePDFPagePlan
    let pageNumber: Int
    let pageCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if plan.showsSummary {
                summarySection
            }

            if plan.showsTableHeading {
                if plan.showsSummary {
                    Spacer().frame(height: FinancePDFLayout.blockSpacing)
                }
                sectionHeading(String(localized: "Buchungen"), detail: String(localized: "\(report.transactions.count) gesamt"))
            }

            if !plan.range.isEmpty {
                tableHeader
                transactionRows
            }

            Spacer(minLength: 0)
            footer
        }
        .foregroundStyle(ReportStyle.ink)
        .frame(
            width: FinancePDFLayout.contentWidth,
            height: FinancePDFLayout.contentHeight,
            alignment: .topLeading
        )
        .padding(FinancePDFLayout.margin)
        .background(Color.white)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBlock
            Spacer().frame(height: FinancePDFLayout.blockSpacing)
            summaryCards
            statsRow
            filterBlock
            periodChartBlock
            categoryBlock
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Finanzen")
                .font(.system(size: 26, weight: .bold))
            Text(FinancePDFFormatter.range(report.interval))
                .font(.system(size: 11))
                .foregroundStyle(ReportStyle.mutedInk)
            Rectangle()
                .fill(report.palette.accent)
                .frame(width: 46, height: 3)
                .padding(.top, 2)
        }
        .frame(height: FinancePDFLayout.titleBlockHeight, alignment: .topLeading)
    }

    private var summaryCards: some View {
        HStack(spacing: 10) {
            summaryCard(title: String(localized: "Einnahmen"), value: report.income, color: report.palette.income)
            summaryCard(title: String(localized: "Ausgaben"), value: report.expenses, color: report.palette.expense)
            summaryCard(
                title: String(localized: "Saldo"),
                value: report.balance,
                color: report.balance >= 0 ? report.palette.income : report.palette.expense
            )
        }
        .frame(height: FinancePDFLayout.summaryCardHeight)
    }

    private func summaryCard(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(ReportStyle.mutedInk)
            Text(FinancePDFFormatter.currency(value))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ReportStyle.cardFill, in: RoundedRectangle(cornerRadius: 7))
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            inlineStat(String(localized: "Ø Ausgaben je Tag"), FinancePDFFormatter.currency(report.averageDailyExpenses))

            if let largestExpense = report.largestExpense {
                inlineStat(
                    String(localized: "Größte Ausgabe"),
                    "\(FinancePDFFormatter.currency(-largestExpense.amount)) · \(largestExpense.category)"
                )
            }

            if let savingsRate = report.savingsRate {
                inlineStat(String(localized: "Sparquote"), FinancePDFFormatter.share(savingsRate))
            }

            inlineStat(String(localized: "Zeitraum"), String(localized: "\(report.dayCount) Tage"))
        }
        .frame(height: FinancePDFLayout.statsRowHeight, alignment: .center)
    }

    private func inlineStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 7.5, weight: .medium))
                .foregroundStyle(ReportStyle.mutedInk)
            Text(value)
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var filterBlock: some View {
        if !report.filters.isEmpty {
            Spacer().frame(height: FinancePDFLayout.blockSpacing)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(report.filters.enumerated()), id: \.offset) { _, filter in
                    Text(filter)
                        .font(.system(size: 9))
                        .foregroundStyle(ReportStyle.mutedInk)
                        .frame(height: FinancePDFLayout.filterLineHeight, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var periodChartBlock: some View {
        if report.showsPeriodChart {
            Spacer().frame(height: FinancePDFLayout.blockSpacing)

            sectionHeading(String(localized: "Ausgaben je \(report.periodGranularity.unitName)"), detail: chartDetail)
            periodChart
            periodLabels
        }
    }

    private var chartDetail: String {
        let average = String(localized: "Ø \(FinancePDFFormatter.currency(chartAverage))")
        guard report.hiddenPeriodCount > 0 else { return average }
        return String(localized: "letzte \(report.periodBuckets.count) \(report.periodGranularity.pluralName) · \(average)")
    }

    private var chartMaximum: Double {
        report.periodBuckets.map(\.expenses).max() ?? 0
    }

    private var chartAverage: Double {
        guard !report.periodBuckets.isEmpty else { return 0 }
        return report.periodBuckets.reduce(0) { $0 + $1.expenses } / Double(report.periodBuckets.count)
    }

    private var slotWidth: CGFloat {
        FinancePDFLayout.contentWidth / CGFloat(max(report.periodBuckets.count, 1))
    }

    private var barWidth: CGFloat {
        min(16, max(2, slotWidth - 4))
    }

    private var periodChart: some View {
        let maximum = chartMaximum
        let plotHeight = FinancePDFLayout.chartPlotHeight - 12
        let averageOffset = (maximum > 0 ? CGFloat(chartAverage / maximum) * plotHeight : 0).rounded()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("max \(FinancePDFFormatter.roundedCurrency(maximum))")
                    .font(.system(size: 7.5))
                    .foregroundStyle(ReportStyle.mutedInk)
                    .fixedSize()
                Rectangle()
                    .fill(ReportStyle.hairline)
                    .frame(height: 1)
            }
            .frame(height: 11)

            HStack(spacing: 0) {
                ForEach(Array(report.periodBuckets.enumerated()), id: \.offset) { _, bucket in
                    bar(bucket.expenses, maximum: maximum, plotHeight: plotHeight)
                        .frame(width: slotWidth, height: plotHeight, alignment: .bottom)
                }
            }
            .frame(height: plotHeight, alignment: .bottom)
            .overlay(alignment: .bottom) {
                if averageOffset > 0 {
                    averageLine
                        .padding(.bottom, averageOffset)
                }
            }

            Rectangle()
                .fill(ReportStyle.hairline)
                .frame(height: 1)
        }
        .frame(height: FinancePDFLayout.chartPlotHeight, alignment: .bottom)
    }

    private func bar(_ value: Double, maximum: Double, plotHeight: CGFloat) -> some View {
        let ratio = maximum > 0 ? value / maximum : 0
        let height = value > 0 ? max(1, CGFloat(ratio) * plotHeight) : 0

        return RoundedRectangle(cornerRadius: 1)
            .fill(report.palette.expense)
            .frame(width: barWidth, height: height)
    }

    // ImageRenderer zeichnet mit Maßstab 1 in den PDF-Kontext: Eine Fläche unter 1 pt Höhe
    // verschwindet, sobald Ober- und Unterkante auf dieselbe ganze Zahl runden. Höhe und Versatz
    // müssen deshalb ganzzahlig bleiben.
    private var averageLine: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<Int(FinancePDFLayout.contentWidth / 6), id: \.self) { _ in
                Rectangle()
                    .fill(ReportStyle.mutedInk.opacity(0.8))
                    .frame(width: 3.5, height: 1)
            }
        }
        .frame(width: FinancePDFLayout.contentWidth, height: 1, alignment: .leading)
    }

    private var periodLabels: some View {
        let step = max(1, Int((CGFloat(report.periodBuckets.count) / 12).rounded(.up)))

        return HStack(spacing: 0) {
            ForEach(Array(report.periodBuckets.enumerated()), id: \.offset) { index, bucket in
                Text(index.isMultiple(of: step) ? bucket.shortLabel : "")
                    .font(.system(size: 7))
                    .foregroundStyle(ReportStyle.mutedInk)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: slotWidth, alignment: .leading)
            }
        }
        .frame(height: FinancePDFLayout.chartLabelHeight, alignment: .top)
    }

    @ViewBuilder
    private var categoryBlock: some View {
        let lines = Array(report.categories.prefix(FinancePDFLayout.maximumCategoryLines))
        if !lines.isEmpty {
            Spacer().frame(height: FinancePDFLayout.blockSpacing)
            sectionHeading(String(localized: "Ausgaben nach Kategorie"), detail: hiddenCategoryDetail)
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    categoryRow(line)
                }
            }
        }
    }

    private var hiddenCategoryDetail: String? {
        let hidden = report.categories.count - FinancePDFLayout.maximumCategoryLines
        return hidden > 0 ? String(localized: "+\(hidden) weitere") : nil
    }

    private func categoryRow(_ line: FinancePDFCategoryLine) -> some View {
        HStack(spacing: ReportStyle.columnSpacing) {
            Text(line.name)
                .font(.system(size: 10))
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ReportStyle.hairline)
                        .frame(height: 5)
                    Capsule()
                        .fill(report.palette.accent)
                        .frame(width: max(2, geometry.size.width * line.share), height: 5)
                }
                .frame(height: geometry.size.height, alignment: .center)
            }

            Text(FinancePDFFormatter.currency(line.amount))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .frame(width: ReportStyle.amountColumn, alignment: .trailing)

            Text(FinancePDFFormatter.share(line.share))
                .font(.system(size: 9))
                .foregroundStyle(ReportStyle.mutedInk)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
        .frame(height: FinancePDFLayout.categoryRowHeight)
    }

    private func sectionHeading(_ title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            if let detail {
                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(ReportStyle.mutedInk)
            }
        }
        .frame(height: FinancePDFLayout.sectionHeadingHeight, alignment: .bottom)
    }

    private var tableHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: ReportStyle.columnSpacing) {
                Text("Datum")
                    .frame(width: ReportStyle.dateColumn, alignment: .leading)
                Text("Beschreibung")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Kategorie")
                    .frame(width: ReportStyle.categoryColumn, alignment: .leading)
                Text("Betrag")
                    .frame(width: ReportStyle.amountColumn, alignment: .trailing)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(ReportStyle.mutedInk)
            .frame(height: FinancePDFLayout.tableHeaderHeight - 1, alignment: .bottom)

            Rectangle()
                .fill(ReportStyle.hairline)
                .frame(height: 1)
        }
        .frame(height: FinancePDFLayout.tableHeaderHeight)
    }

    private var transactionRows: some View {
        VStack(spacing: 0) {
            ForEach(plan.range, id: \.self) { index in
                transactionRow(report.transactions[index], isStriped: index.isMultiple(of: 2))
            }
        }
    }

    private func transactionRow(_ transaction: FinanceExportTransaction, isStriped: Bool) -> some View {
        HStack(spacing: ReportStyle.columnSpacing) {
            Text(FinancePDFFormatter.day(transaction.date))
                .foregroundStyle(ReportStyle.mutedInk)
                .monospacedDigit()
                .frame(width: ReportStyle.dateColumn, alignment: .leading)

            Text(transaction.title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(transaction.category)
                .foregroundStyle(ReportStyle.mutedInk)
                .lineLimit(1)
                .frame(width: ReportStyle.categoryColumn, alignment: .leading)

            Text(FinancePDFFormatter.currency(transaction.amount))
                .fontWeight(.medium)
                .foregroundStyle(transaction.amount < 0 ? ReportStyle.ink : report.palette.income)
                .monospacedDigit()
                .frame(width: ReportStyle.amountColumn, alignment: .trailing)
        }
        .font(.system(size: 9.5))
        .padding(.horizontal, 4)
        .frame(height: FinancePDFLayout.transactionRowHeight)
        .background(isStriped ? ReportStyle.stripe : Color.white)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(ReportStyle.hairline)
                .frame(height: 1)

            HStack {
                Text("YuTrack · erstellt am \(FinancePDFFormatter.day(report.generatedAt))")
                Spacer()
                Text("Seite \(pageNumber) von \(pageCount)")
            }
            .font(.system(size: 8))
            .foregroundStyle(ReportStyle.mutedInk)
            .frame(maxHeight: .infinity)
        }
        .frame(height: FinancePDFLayout.footerHeight)
    }
}

@MainActor
enum FinancePDFRenderer {
    // Das Rendern läuft zwingend auf dem Main-Actor (ImageRenderer). Ohne die Pause nach jeder
    // Seite bliebe eine Fortschrittsanzeige während des Exports stehen.
    static func data(for report: FinancePDFReport) async -> Data? {
        let plans = FinancePDFLayout.pages(for: report)
        let output = NSMutableData()

        guard let consumer = CGDataConsumer(data: output) else { return nil }
        var mediaBox = CGRect(origin: .zero, size: FinancePDFLayout.pageSize)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        for (index, plan) in plans.enumerated() {
            let page = FinancePDFPage(
                report: report,
                plan: plan,
                pageNumber: index + 1,
                pageCount: plans.count
            )

            let renderer = ImageRenderer(content: page)
            renderer.proposedSize = ProposedViewSize(
                width: FinancePDFLayout.pageSize.width,
                height: FinancePDFLayout.pageSize.height
            )

            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()

            if index < plans.count - 1 {
                await Task.yield()
            }
        }

        context.closePDF()
        return output as Data
    }
}
