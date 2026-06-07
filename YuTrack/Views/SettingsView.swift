import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WeightLog.date, order: .reverse) private var weightLogs: [WeightLog]

    @AppStorage("targetWeightKilograms") private var targetWeightKilograms: Double = 0
    @AppStorage("heightCentimeters") private var heightCentimeters: Double = 0
    @AppStorage("ageYears") private var ageYears: Int = 0
    @AppStorage("profileSex") private var profileSex: String = ProfileSex.other.rawValue
    @AppStorage("activityFactor") private var activityFactor: Double = 1.35
    @AppStorage("isDarkMode") private var isDarkMode: Bool = false

    @State private var currentWeightInput: Double?
    @State private var alertMessage: String?
    @State private var isImportingHealth = false

    private let healthProfileService = HealthProfileService()
    private let targetCalculator = NutritionTargetCalculator()

    private var selectedSex: Binding<ProfileSex> {
        Binding(
            get: { ProfileSex(rawValue: profileSex) ?? .other },
            set: { profileSex = $0.rawValue }
        )
    }

    private var profile: NutritionGoalProfile {
        NutritionGoalProfile(
            targetWeightKilograms: targetWeightKilograms,
            heightCentimeters: heightCentimeters,
            ageYears: ageYears,
            sex: ProfileSex(rawValue: profileSex) ?? .other,
            activityFactor: activityFactor
        )
    }

    private var previewTargets: NutritionTargets {
        targetCalculator.targets(profile: profile, weightLogs: weightLogs, foodLogs: [])
    }

    private var latestWeight: WeightLog? {
        weightLogs.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ziel") {
                    LabeledContent("Aktuelles Gewicht") {
                        Text(latestWeight.map { String(format: "%.1f kg", $0.weightKilograms) } ?? "Nicht gesetzt")
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        TextField("Neues Gewicht", value: $currentWeightInput, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                        Text("kg")
                            .foregroundStyle(.secondary)
                    }

                    Button("Gewicht speichern") {
                        saveCurrentWeight()
                    }
                    .disabled((currentWeightInput ?? 0) <= 0)

                    HStack {
                        TextField("Zielgewicht", value: $targetWeightKilograms, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                        Text("kg")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Profil") {
                    HStack {
                        TextField("Koerpergroesse", value: $heightCentimeters, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                        Text("cm")
                            .foregroundStyle(.secondary)
                    }

                    Stepper(value: $ageYears, in: 0...120) {
                        LabeledContent("Alter", value: ageYears > 0 ? "\(ageYears) Jahre" : "Nicht gesetzt")
                    }

                    Picker("Geschlecht", selection: selectedSex) {
                        ForEach(ProfileSex.allCases) { sex in
                            Text(sex.rawValue).tag(sex)
                        }
                    }

                    Picker("Aktivitaet", selection: $activityFactor) {
                        Text("Niedrig").tag(1.2)
                        Text("Leicht").tag(1.35)
                        Text("Moderat").tag(1.55)
                        Text("Hoch").tag(1.75)
                    }
                }

                Section("Health App") {
                    Button {
                        importHealthProfile()
                    } label: {
                        if isImportingHealth {
                            ProgressView()
                        } else {
                            Label("Daten aus Health importieren", systemImage: "heart.text.square")
                        }
                    }
                    .disabled(isImportingHealth)

                    Text("Liest Gewicht, Koerpergroesse, Alter und Geschlecht, wenn HealthKit im Target aktiviert ist und du den Zugriff erlaubst.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Dynamische Zielwerte") {
                    LabeledContent("Kalorien", value: "\(previewTargets.calories) kcal")
                    LabeledContent("Protein", value: String(format: "%.1f g", previewTargets.proteinGrams))
                    LabeledContent("Fett", value: String(format: "%.1f g", previewTargets.fatGrams))
                    LabeledContent("Carbs", value: String(format: "%.1f g", previewTargets.carbohydrateGrams))

                    if let trendWeight = previewTargets.currentTrendWeight {
                        LabeledContent("Trendgewicht", value: String(format: "%.1f kg", trendWeight))
                    }

                    if let weeklyTrend = previewTargets.weeklyWeightTrend {
                        LabeledContent("Trend", value: String(format: "%+.2f kg/Woche", weeklyTrend))
                    }

                    Text(previewTargets.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Erscheinungsbild") {
                    Toggle("Dark Mode erzwingen", isOn: $isDarkMode)
                }

                Section("Über YuTrack") {
                    LabeledContent("Version", value: "0.1.0 (MVP)")
                    LabeledContent("Entwickler", value: "Paul Simon")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { dismissSettingsKeyboard() }
                }
            }
            .alert("Profil", isPresented: alertBinding) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(alertMessage ?? "")
            }
            .onAppear {
                currentWeightInput = latestWeight?.weightKilograms
            }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private func saveCurrentWeight() {
        guard let currentWeightInput, currentWeightInput > 0 else { return }
        modelContext.insert(WeightLog(weightKilograms: currentWeightInput, source: "Manuell"))
        alertMessage = "Gewicht gespeichert."
    }

    private func importHealthProfile() {
        isImportingHealth = true
        Task {
            do {
                let imported = try await healthProfileService.importProfile()
                await MainActor.run {
                    if let weight = imported.weightKilograms {
                        currentWeightInput = weight
                    }
                    _ = HealthDataSync.mergeWeightSamples(
                        imported.weightSamples,
                        into: modelContext,
                        existingLogs: weightLogs
                    )
                    if let height = imported.heightCentimeters {
                        heightCentimeters = height
                    }
                    if let age = imported.ageYears {
                        ageYears = age
                    }
                    if let sex = imported.sex {
                        profileSex = sex.rawValue
                    }
                    isImportingHealth = false
                    alertMessage = "Health-Daten importiert."
                }
            } catch {
                await MainActor.run {
                    isImportingHealth = false
                    alertMessage = error.localizedDescription
                }
            }
        }
    }
}

private func dismissSettingsKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
