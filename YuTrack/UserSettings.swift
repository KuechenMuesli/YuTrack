import Foundation
import SwiftData
import SwiftUI

enum AppAppearance: String, CaseIterable, Codable, Identifiable {
    case system = "System"
    case light = "Hell"
    case dark = "Dunkel"
    
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Hell")
        case .dark: String(localized: "Dunkel")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppTheme: String, CaseIterable, Codable, Identifiable {
    case standard = "Standard"
    case monochrome = "Schwarz/Weiß"
    case lavender = "Lavendel"
    
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .monochrome: String(localized: "Schwarz/Weiß")
        case .lavender: String(localized: "Lavendel")
        }
    }

    var primaryAccent: Color {
        switch self {
        case .standard: return .orange
        case .monochrome: return .primary
        case .lavender: return .purple
        }
    }
    
    var proteinColor: Color {
        switch self {
        case .standard: return .blue
        case .monochrome: return .primary
        case .lavender: return .indigo
        }
    }
    
    var carbColor: Color {
        switch self {
        case .standard: return .green
        case .monochrome: return .primary
        case .lavender: return .mint
        }
    }
    
    var fatColor: Color {
        switch self {
        case .standard: return .pink
        case .monochrome: return .primary
        case .lavender: return .pink
        }
    }
    
    var incomeColor: Color { carbColor }
    var expenseColor: Color { fatColor }
}

@Model
class UserSettings {
    @Attribute(.unique) var id: String = "singleton"
    var targetWeightKilograms: Double = 0
    var heightCentimeters: Double = 0
    var ageYears: Int = 0
    var profileSex: String = "Andere"
    var activityFactor: Double = 1.35
    
    // Make these optional to handle migration from old records smoothly
    var appearanceValue: AppAppearance? = AppAppearance.system
    var themeValue: AppTheme? = AppTheme.standard
    
    // Computed properties for easy access
    var appearance: AppAppearance {
        get { appearanceValue ?? .system }
        set { appearanceValue = newValue }
    }
    
    var theme: AppTheme {
        get { themeValue ?? .standard }
        set { themeValue = newValue }
    }
    
    init(
        targetWeightKilograms: Double = 0,
        heightCentimeters: Double = 0,
        ageYears: Int = 0,
        profileSex: String = "Andere",
        activityFactor: Double = 1.35,
        appearance: AppAppearance = .system,
        theme: AppTheme = .standard
    ) {
        self.targetWeightKilograms = targetWeightKilograms
        self.heightCentimeters = heightCentimeters
        self.ageYears = ageYears
        self.profileSex = profileSex
        self.activityFactor = activityFactor
        self.appearanceValue = appearance
        self.themeValue = theme
    }
}
