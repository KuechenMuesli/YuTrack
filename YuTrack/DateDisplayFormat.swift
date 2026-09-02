import Foundation
import SwiftUI

nonisolated enum DateDisplayFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case system = "Gerät"
    case german = "Deutsch"
    case british = "Britisch"
    case american = "US"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: String(localized: "Gerät")
        case .german: String(localized: "Deutsch")
        case .british: String(localized: "Britisch")
        case .american: String(localized: "US")
        }
    }

    var locale: Locale {
        switch self {
        case .system: Locale.autoupdatingCurrent
        case .german: Locale(identifier: "de_DE")
        case .british: Locale(identifier: "en_GB")
        case .american: Locale(identifier: "en_US")
        }
    }

    var example: String {
        DateDisplay.sampleDate.formatted(.dateTime.day().month().year().locale(locale))
    }
}

nonisolated extension DateDisplayFormat {
    static let storageKey = "dateDisplayFormat"

    static var current: DateDisplayFormat {
        get {
            guard let stored = UserDefaults.standard.string(forKey: storageKey) else { return .system }
            return DateDisplayFormat(rawValue: stored) ?? .system
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }
}

// Anzeigeformate laufen ueber diese eine Stelle. Datei- und Austauschformate nicht: CSV-Export,
// Importer und Backup bleiben bei ihren festen Locales, sonst liest die App ihre eigenen Dateien
// nicht mehr.
nonisolated enum DateDisplay {
    static let sampleDate = Date(timeIntervalSince1970: 1_798_675_200)

    static func styled(
        _ style: Date.FormatStyle,
        format: DateDisplayFormat = .current
    ) -> Date.FormatStyle {
        style.locale(format.locale)
    }
}

private struct DateDisplayFormatEnvironmentKey: EnvironmentKey {
    nonisolated static let defaultValue = DateDisplayFormat.current
}

nonisolated extension EnvironmentValues {
    var dateDisplayFormat: DateDisplayFormat {
        get { self[DateDisplayFormatEnvironmentKey.self] }
        set { self[DateDisplayFormatEnvironmentKey.self] = newValue }
    }
}
