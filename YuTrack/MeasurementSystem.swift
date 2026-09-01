import Foundation
import SwiftUI

nonisolated enum MeasurementSystem: String, CaseIterable, Codable, Identifiable, Sendable {
    case metric = "Metrisch"
    case imperial = "Imperial"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .metric: String(localized: "Metrisch")
        case .imperial: String(localized: "Imperial")
        }
    }

    var summary: String {
        switch self {
        case .metric: String(localized: "kg, cm, g, ml")
        case .imperial: String(localized: "lb, ft, oz, fl oz")
        }
    }
}

nonisolated extension MeasurementSystem {
    static let storageKey = "measurementSystem"

    static var deviceDefault: MeasurementSystem {
        Locale.current.measurementSystem == .metric ? .metric : .imperial
    }

    static var current: MeasurementSystem {
        get {
            guard let stored = UserDefaults.standard.string(forKey: storageKey) else { return deviceDefault }
            return MeasurementSystem(rawValue: stored) ?? deviceDefault
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }
}

nonisolated enum BodyMeasurement {
    static let kilogramsPerPound = 0.45359237
    static let centimetersPerInch = 2.54
    static let inchesPerFoot = 12

    static func weightUnit(_ system: MeasurementSystem = .current) -> String {
        switch system {
        case .metric: "kg"
        case .imperial: "lb"
        }
    }

    static func displayWeight(kilograms: Double, system: MeasurementSystem = .current) -> Double {
        switch system {
        case .metric: kilograms
        case .imperial: kilograms / kilogramsPerPound
        }
    }

    static func kilograms(fromDisplayWeight value: Double, system: MeasurementSystem = .current) -> Double {
        switch system {
        case .metric: value
        case .imperial: value * kilogramsPerPound
        }
    }

    static func formattedWeight(
        kilograms: Double,
        fractionDigits: Int = 1,
        system: MeasurementSystem = .current
    ) -> String {
        String(
            format: "%.\(fractionDigits)f %@",
            displayWeight(kilograms: kilograms, system: system),
            weightUnit(system)
        )
    }

    static func formattedWeeklyTrend(kilograms: Double, system: MeasurementSystem = .current) -> String {
        String(
            format: String(localized: "%+.2f %@/Woche"),
            displayWeight(kilograms: kilograms, system: system),
            weightUnit(system)
        )
    }

    static func totalInches(fromCentimeters centimeters: Double) -> Int {
        Int((centimeters / centimetersPerInch).rounded())
    }

    static func feetAndInches(fromCentimeters centimeters: Double) -> (feet: Int, inches: Int) {
        let inches = totalInches(fromCentimeters: centimeters)
        return (inches / inchesPerFoot, inches % inchesPerFoot)
    }

    static func centimeters(feet: Int, inches: Int) -> Double {
        Double(feet * inchesPerFoot + inches) * centimetersPerInch
    }

    static func formattedHeight(centimeters: Double, system: MeasurementSystem = .current) -> String {
        switch system {
        case .metric:
            return String(format: "%.0f cm", centimeters)
        case .imperial:
            let parts = feetAndInches(fromCentimeters: centimeters)
            return String(format: "%d′ %d″", parts.feet, parts.inches)
        }
    }
}

private struct MeasurementSystemEnvironmentKey: EnvironmentKey {
    nonisolated static let defaultValue = MeasurementSystem.current
}

nonisolated extension EnvironmentValues {
    var measurementSystem: MeasurementSystem {
        get { self[MeasurementSystemEnvironmentKey.self] }
        set { self[MeasurementSystemEnvironmentKey.self] = newValue }
    }
}
