import SwiftUI
import SwiftData

struct MacroDetailSheet: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]
    @Environment(\.dismiss) private var dismiss

    let macro: MacroKind
    let initialDate: Date
    let logs: [FoodLog]

    @State private var selectedDate: Date

    init(macro: MacroKind, initialDate: Date, logs: [FoodLog]) {
        self.macro = macro
        self.initialDate = initialDate
        self.logs = logs
        self._selectedDate = State(initialValue: initialDate)
    }

    private var theme: AppTheme {
        settings.first?.theme ?? .standard
    }

    private var macroColor: Color {
        macro.color(for: theme)
    }

    private var chartDays: [MacroChartDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: initialDate)
        return (-89...0).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            let dayStart = calendar.startOfDay(for: day)
            let dayLogs = logs.filter { calendar.isDate($0.date, inSameDayAs: dayStart) }
            let total = dayLogs.reduce(0.0) { $0 + macro.grams(from: $1) }
            return MacroChartDay(date: dayStart, grams: total)
        }
    }

    private var selectedDayLogs: [MacroFoodEntry] {
        let calendar = Calendar.current
        return logs
            .filter { calendar.isDate($0.date, inSameDayAs: selectedDate) }
            .map { log in
                MacroFoodEntry(
                    id: log.id,
                    name: log.name,
                    grams: macro.grams(from: log),
                    calories: log.calories,
                    icon: FoodIconResolver.icon(for: log.name, barcode: log.barcode, explicitIcon: log.icon, rules: foodIconRules)
                )
            }
            .sorted { $0.grams > $1.grams }
    }

    private var selectedDayTotal: Double {
        selectedDayLogs.reduce(0) { $0 + $1.grams }
    }

    private var maxGrams: Double {
        chartDays.map(\.grams).max() ?? 1
    }

    private var selectedDayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(selectedDate) {
            return String(localized: "Heute")
        }
        if calendar.isDateInYesterday(selectedDate) {
            return String(localized: "Gestern")
        }
        return selectedDate.formatted(
            DateDisplay.styled(.dateTime.weekday(.abbreviated).day().month(.abbreviated), format: dateDisplayFormat)
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header with total
                    VStack(spacing: 4) {
                        Text(selectedDayTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("\(selectedDayTotal, specifier: "%.1f") g")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(macroColor)
                            .contentTransition(.numericText())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    // Bar chart
                    MacroBarChart(
                        days: chartDays,
                        selectedDate: $selectedDate,
                        macroColor: macroColor,
                        maxGrams: maxGrams
                    )
                    .frame(height: 160)
                    .padding(.horizontal)

                    // Food list
                    if selectedDayLogs.isEmpty {
                        ContentUnavailableView(
                            "Keine Einträge",
                            systemImage: "fork.knife",
                            description: Text("An diesem Tag wurden keine Lebensmittel erfasst.")
                        )
                        .padding(.top, 20)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(selectedDayLogs) { entry in
                                MacroFoodRow(entry: entry, macroColor: macroColor, macroTitle: macro.title)

                                if entry.id != selectedDayLogs.last?.id {
                                    Divider()
                                        .padding(.leading, 60)
                                }
                            }
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(macro.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct MacroChartDay: Identifiable {
    let id = UUID()
    let date: Date
    let grams: Double
}

struct MacroFoodEntry: Identifiable {
    let id: UUID
    let name: String
    let grams: Double
    let calories: Int
    let icon: String
}

struct MacroBarChart: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    let days: [MacroChartDay]
    @Binding var selectedDate: Date
    let macroColor: Color
    let maxGrams: Double

    var body: some View {
        GeometryReader { proxy in
            let barSpacing: CGFloat = 6
            let visibleDays: CGFloat = 14
            let totalVisibleSpacing = barSpacing * (visibleDays - 1)
            let barWidth = max((proxy.size.width - 32 - totalVisibleSpacing) / visibleDays, 16)
            let chartHeight = proxy.size.height - 20 // Reserve space for labels
            let averageGrams = days.reduce(0.0) { $0 + $1.grams } / Double(max(days.count, 1))

            ZStack(alignment: .topLeading) {
                ScrollViewReader { scrollProxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            HStack(alignment: .bottom, spacing: barSpacing) {
                                ForEach(days) { day in
                                    let isSelected = Calendar.current.isDate(day.date, inSameDayAs: selectedDate)
                                    let barHeight = maxGrams > 0
                                        ? max(CGFloat(day.grams / maxGrams) * chartHeight, day.grams > 0 ? 4 : 0)
                                        : 0

                                    VStack(spacing: 3) {
                                        Spacer(minLength: 0)

                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(isSelected ? macroColor : macroColor.opacity(0.35))
                                            .frame(width: barWidth, height: barHeight)

                                        Text(day.date.formatted(DateDisplay.styled(.dateTime.day(), format: dateDisplayFormat)))
                                            .font(.system(size: 8, weight: isSelected ? .bold : .regular))
                                            .foregroundStyle(isSelected ? .primary : .secondary)
                                            .frame(height: 14)
                                    }
                                    .frame(width: barWidth)
                                    .contentShape(Rectangle())
                                    .id(day.id)
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.15)) {
                                            selectedDate = day.date
                                        }
                                        UISelectionFeedbackGenerator().selectionChanged()
                                    }
                                }
                            }
                            .frame(height: proxy.size.height, alignment: .bottom)

                            // Average line (scrolling with bars)
                            if averageGrams > 0 && maxGrams > 0 {
                                let yOffset = proxy.size.height - 17 - (CGFloat(averageGrams / maxGrams) * chartHeight)
                                let totalWidth = CGFloat(days.count) * (barWidth + barSpacing)
                                
                                Path { path in
                                    path.move(to: CGPoint(x: 0, y: yOffset))
                                    path.addLine(to: CGPoint(x: totalWidth, y: yOffset))
                                }
                                .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                                .foregroundStyle(macroColor.opacity(0.6))
                                .allowsHitTesting(false)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .onAppear {
                        if let selectedDay = days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }) {
                            scrollProxy.scrollTo(selectedDay.id, anchor: .trailing)
                        } else if let last = days.last {
                            scrollProxy.scrollTo(last.id, anchor: .trailing)
                        }
                    }
                    .onChange(of: selectedDate) { _, newDate in
                        if let selectedDay = days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: newDate) }) {
                            withAnimation {
                                scrollProxy.scrollTo(selectedDay.id, anchor: .center)
                            }
                        }
                    }
                }

                // Average label (fixed)
                if averageGrams > 0 && maxGrams > 0 {
                    let yOffset = proxy.size.height - 17 - (CGFloat(averageGrams / maxGrams) * chartHeight)
                    Text("Ø \(averageGrams, specifier: "%.0f") g")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(macroColor)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: 16, y: yOffset - 18)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

struct MacroFoodRow: View {
    let entry: MacroFoodEntry
    let macroColor: Color
    let macroTitle: String

    var body: some View {
        HStack(spacing: 12) {
            FoodIconView(icon: entry.icon)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Text("\(entry.calories) kcal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(entry.grams, specifier: "%.1f") g")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(macroColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
