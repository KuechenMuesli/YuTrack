import Foundation

// Die Uebertragungsform der Kalorien- und Gewichtsdaten. Wie ueberall eigene Typen statt der
// `@Model`-Klassen: die Modelle folgen der Oberflaeche, das Schema dem, was uebertragen wird.
//
// `healthSyncFingerprint` fehlt hier absichtlich. Er haelt fest, was **dieses Geraet** zuletzt
// nach Apple Health geschrieben hat -- verteilt hielte ein zweites Geraet fremde Health-Eintraege
// fuer die eigenen und schriebe nie wieder etwas.
nonisolated struct RemoteFoodLog: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var calories: Int
    var date: Date
    var barcode: String?
    var servingDescription: String?
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    var icon: String?
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteWeightLog: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var weightKilograms: Double
    var date: Date
    var source: String
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFoodLogDayStatus: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var date: Date
    var isComplete: Bool
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

// Das Koerperprofil, an dem die Kalorienziele haengen. Kein Grabstein und keine Kennung: es gibt
// je Konto genau eines, und geloescht wird es nie -- geleert hoechstens.
nonisolated struct RemoteNutritionProfile: Codable, Equatable, Sendable {
    var ownerID: UUID
    var targetWeightKilograms: Double
    var heightCentimeters: Double
    var ageYears: Int
    var sex: String
    var activityFactor: Double
    // Null heisst "nicht gewaehlt" -- siehe `WeeklyWeightChangeRate.effective`. Optional beim
    // Dekodieren, damit ein Server ohne die Spalte die ganze Antwort nicht scheitern laesst.
    var weeklyChangePercent: Double = 0
    var updatedAt: Date

    // Dieselbe Regel wie in `NutritionGoalProfile`: ohne diese drei rechnet der Zielwert nicht.
    var isComplete: Bool {
        targetWeightKilograms > 0 && heightCentimeters > 0 && ageYears > 0
    }

    // Der Inhalt ohne Zeitstempel: `updatedAt` setzt der Server, hier steht "jetzt" -- ein
    // Vergleich der ganzen Struktur waere nie gleich.
    var fingerprint: String {
        [
            String(format: "%.2f", targetWeightKilograms),
            String(format: "%.1f", heightCentimeters),
            String(ageYears),
            sex,
            String(format: "%.3f", activityFactor),
            String(format: "%.3f", weeklyChangePercent)
        ].joined(separator: "\u{1E}")
    }
}

nonisolated struct RemoteDailyCalorieTarget: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var dayKey: Int64
    var date: Date
    var calories: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteCustomFoodRecipe: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var unitName: String
    var calories: Int
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    // Die Zutaten liegen schon lokal als JSON im Modell -- sie hier zu zerlegen hiesse, dieselbe
    // Kodierung an zwei Stellen zu pflegen.
    var ingredientsJSON: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFoodIconRule: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var key: String
    var icon: String
    var productName: String
    var barcode: String?
    var learnedAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFoodServingRule: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var key: String
    var title: String
    var defaultQuantity: Double
    var unit: String
    var gramEquivalent: Double?
    var learnedAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}
