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

    // Als einzige Farbe bewusst unabhaengig vom Theme: Rot warnt vor dem Loeschen, es ist kein
    // Schmuck. Noetig ist sie, weil der Akzent aus `ContentView` bis in die Wisch-Aktionen
    // durchschlaegt und dort das Rot der destruktiven Rolle ueberschreibt.
    var destructiveColor: Color { .red }
}

// Das Minus am Ende einer Zeile, das genau diese Zeile aus einer bearbeitbaren Liste nimmt
// (Erinnerungen, Zeitraeume, Wortfilter). Dasselbe Rot wie `DestructiveRowButton`, aus demselben
// Grund von Hand gesetzt.
struct RemoveRowButton: View {
    var systemImage = "minus.circle.fill"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(AppTheme.standard.destructiveColor)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Entfernen")
    }
}

// Ein zerstoerender Knopf in einer Formularzeile. `role: .destructive` faerbt hier nichts rot:
// `ContentView` legt den Theme-Akzent ueber die ganze Oberflaeche, und ein `Button` faerbt sein
// Label damit **selbst** ein -- was von aussen darueberliegt (`tint`, `foregroundStyle`, ein
// eigener `ButtonStyle`) kommt dagegen nicht an, denn die innere Farbe gewinnt.
//
// Der Ausweg ist derselbe wie bei den Kategoriezeilen in den Einstellungen: `.buttonStyle(.plain)`
// nimmt dem Knopf das Einfaerben ab, und die Farbe steht **im** Label. Deshalb ein eigener View
// und kein Modifier -- ein Modifier kaeme an das Label nicht heran.
struct DestructiveRowButton: View {
    @Environment(\.isEnabled) private var isEnabled

    let title: LocalizedStringResource
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(isEnabled ? AppTheme.standard.destructiveColor : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var label: some View {
        if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }
}

// Das Theme kommt einmal aus `ContentView` in die Umgebung, statt dass jede Zeile den Singleton
// selbst abfragt: eine `@Query` je Zeile heisst eine Abfrage je Zeile und ein Neuzeichnen aller
// Zeilen bei jedem Sichern -- genau der Ruckler beim Scrollen. Dasselbe Muster wie
// `measurementSystem` und `dateDisplayFormat`.
private struct AppThemeEnvironmentKey: EnvironmentKey {
    nonisolated static let defaultValue = AppTheme.standard
}

nonisolated extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeEnvironmentKey.self] }
        set { self[AppThemeEnvironmentKey.self] = newValue }
    }
}

enum AppStartPage: String, CaseIterable, Codable, Identifiable {
    case last = "Letzte Seite"
    case calories = "Kalorien"
    case shopping = "Einkauf"
    case finance = "Finanzen"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .last: String(localized: "Letzte Seite")
        case .calories: String(localized: "Kalorien")
        case .shopping: String(localized: "Einkauf")
        case .finance: String(localized: "Finanzen")
        }
    }
}

enum ShoppingStartDestination: String, CaseIterable, Codable, Identifiable {
    case lastList = "Letzte Liste"
    case overview = "Listenübersicht"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lastList: String(localized: "Letzte Liste")
        case .overview: String(localized: "Listenübersicht")
        }
    }
}

@Model
class UserSettings {
    var id: String = "singleton"
    var targetWeightKilograms: Double = 0
    var heightCentimeters: Double = 0
    var ageYears: Int = 0
    var profileSex: String = "Andere"
    var activityFactor: Double = 1.35
    // Wie schnell es gehen soll, in Prozent des Koerpergewichts je Woche. Der Anteil und nicht
    // das Kilogramm: ein Kilo je Woche ist fuer 60 kg etwas anderes als fuer 110 kg.
    var weeklyWeightChangePercent: Double = 0
    var financeRequiresBiometrics: Bool = false
    var healthExportEnabled: Bool = false

    // Welche Mitteilungen ankommen und wann. Die Uhrzeiten stehen als Minuten seit Mitternacht --
    // ein `Date` traegt hier ein Datum mit, das niemand meint, und waere beim naechsten Tag
    // wieder falsch.
    var recurringReminderMinutes: Int = 9 * 60
    var expenseReminderEnabled: Bool = true
    var expenseReminderMinutes: Int = 20 * 60
    var shoppingItemNotificationsEnabled: Bool = true
    var mentionNotificationsEnabled: Bool = true
    
    // Make these optional to handle migration from old records smoothly
    var appearanceValue: AppAppearance? = AppAppearance.system
    var themeValue: AppTheme? = AppTheme.standard
    var startPageValue: AppStartPage? = AppStartPage.last
    var shoppingStartDestinationValue: ShoppingStartDestination? = ShoppingStartDestination.lastList
    var measurementSystemValue: MeasurementSystem?
    var dateDisplayFormatValue: DateDisplayFormat?

    // Wie man in geteilten Einkaufslisten bei anderen erscheint. Der Slot ist ein Index in
    // eine feste, kleine Farbpalette (ShoppingParticipantColorSlot) -- beim ersten Bedarf
    // zufaellig belegt, in den Einstellungen frei aenderbar. Das Foto bleibt bewusst klein
    // (Avatar-Groesse), weil es unveraendert in jede geteilte Liste mitgeschickt wird, der
    // die Person angehoert.
    // CloudKit gibt einem den eigenen Apple-ID-Namen nie heraus -- nur andere sehen ihn.
    // Fuer die eigenen Initialen im Avatar muss er deshalb einmal selbst eingetragen werden.
    var shareDisplayName: String?
    var shareAvatarColorSlot: Int?
    // Wer einen Artikel aufgeschrieben hat, steht als Bild am Zeilenende. In einer Liste, die man
    // allein fuehrt, sagt es nichts -- abschaltbar, standardmaessig an.
    var showsShoppingParticipantAvatars: Bool = true
    var shareAvatarPhotoData: Data?
    // Der zuletzt hochgeladene Stand des eigenen Bildes. Ohne ihn liefe es bei jedem Abgleich
    // erneut hoch -- und ein ausgetauschtes Bild fiele nicht auf.
    var shareAvatarPhotoFingerprint: String?
    // Das ungeschnittene Bild, aus dem der Avatar entstanden ist. Nur hier auf dem Geraet und nie
    // auf dem Server: es dient allein dazu, den Ausschnitt spaeter noch einmal verschieben zu
    // koennen -- aus dem fertigen Quadrat liesse sich das nicht mehr herausholen.
    @Attribute(.externalStorage) var shareAvatarSourcePhotoData: Data?
    
    // Computed properties for easy access
    // Der Name, unter dem man selbst in geteilten Listen erscheint -- ein leerer Eintrag zaehlt
    // wie keiner, sonst stuende dort ein Avatar ohne Initialen.
    var shareDisplayNameForAvatar: String? {
        shareDisplayName?.nilIfEmpty
    }

    var appearance: AppAppearance {
        get { appearanceValue ?? .system }
        set { appearanceValue = newValue }
    }
    
    var theme: AppTheme {
        get { themeValue ?? .standard }
        set { themeValue = newValue }
    }

    var startPage: AppStartPage {
        get { startPageValue ?? .last }
        set { startPageValue = newValue }
    }

    var shoppingStartDestination: ShoppingStartDestination {
        get { shoppingStartDestinationValue ?? .lastList }
        set { shoppingStartDestinationValue = newValue }
    }

    var measurementSystem: MeasurementSystem {
        get { measurementSystemValue ?? MeasurementSystem.current }
        set {
            measurementSystemValue = newValue
            MeasurementSystem.current = newValue
        }
    }

    // Der Abzug fuer alles ohne View. Als ein Wert, damit `ContentView` ihn mit einem einzigen
    // `onChange` mitschreiben kann -- vier einzelne Beobachter waeren vier Stellen, an denen einer
    // fehlen kann.
    var notificationPreferences: NotificationPreferences {
        get {
            NotificationPreferences(
                recurringTransactionMinutes: recurringReminderMinutes,
                expenseReminderEnabled: expenseReminderEnabled,
                expenseReminderMinutes: expenseReminderMinutes,
                shoppingItemsEnabled: shoppingItemNotificationsEnabled,
                mentionsEnabled: mentionNotificationsEnabled
            )
        }
        set {
            recurringReminderMinutes = NotificationTimeOfDay.clamped(newValue.recurringTransactionMinutes)
            expenseReminderEnabled = newValue.expenseReminderEnabled
            expenseReminderMinutes = NotificationTimeOfDay.clamped(newValue.expenseReminderMinutes)
            shoppingItemNotificationsEnabled = newValue.shoppingItemsEnabled
            mentionNotificationsEnabled = newValue.mentionsEnabled
        }
    }

    var dateDisplayFormat: DateDisplayFormat {
        get { dateDisplayFormatValue ?? DateDisplayFormat.current }
        set {
            dateDisplayFormatValue = newValue
            DateDisplayFormat.current = newValue
        }
    }
    
    init(
        targetWeightKilograms: Double = 0,
        heightCentimeters: Double = 0,
        ageYears: Int = 0,
        profileSex: String = "Andere",
        activityFactor: Double = 1.35,
        weeklyWeightChangePercent: Double = 0,
        financeRequiresBiometrics: Bool = false,
        appearance: AppAppearance = .system,
        theme: AppTheme = .standard,
        startPage: AppStartPage = .last,
        shoppingStartDestination: ShoppingStartDestination = .lastList,
        measurementSystem: MeasurementSystem? = nil,
        dateDisplayFormat: DateDisplayFormat? = nil
    ) {
        self.targetWeightKilograms = targetWeightKilograms
        self.heightCentimeters = heightCentimeters
        self.ageYears = ageYears
        self.profileSex = profileSex
        self.activityFactor = activityFactor
        self.weeklyWeightChangePercent = weeklyWeightChangePercent
        self.financeRequiresBiometrics = financeRequiresBiometrics
        self.appearanceValue = appearance
        self.themeValue = theme
        self.startPageValue = startPage
        self.shoppingStartDestinationValue = shoppingStartDestination
        self.measurementSystemValue = measurementSystem
        self.dateDisplayFormatValue = dateDisplayFormat
    }
}


nonisolated extension String {
    // Ein leeres Feld ist kein Name, sondern ein nicht gesetztes Feld.
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
