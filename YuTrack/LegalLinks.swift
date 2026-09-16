import Foundation

// Die Adressen der Website, die die App verlinkt. Die Seite gibt es auf Deutsch (Wurzel) und
// Englisch (`/en/`); welche Fassung aufgeht, folgt der Sprache, in der die App gerade laeuft --
// wer die App auf Englisch nutzt, soll nicht auf einer deutschen Datenschutzerklaerung landen.
// Rein und per `swift LegalLinks.swift` gegen die Sprachkennungen pruefbar.
nonisolated enum LegalLinks {
    static let site = URL(string: "https://yutrack.app")!

    // Apples Standard-EULA gilt fuer Abos, die ueber den App Store laufen; Apple verlangt im
    // Kaufblatt diesen Link und den zur Datenschutzerklaerung nebeneinander.
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    static func privacyPolicy(languageCode: String? = Locale.current.language.languageCode?.identifier) -> URL {
        site.appending(path: path(forLanguage: languageCode, german: "datenschutz", english: "en/privacy"))
    }

    static func imprint(languageCode: String? = Locale.current.language.languageCode?.identifier) -> URL {
        site.appending(path: path(forLanguage: languageCode, german: "impressum", english: "en/legal-notice"))
    }

    // Deutsch ist die Ausgangssprache der App und der Seite; alles andere bekommt Englisch.
    static func path(forLanguage languageCode: String?, german: String, english: String) -> String {
        let code = (languageCode ?? "de").lowercased()
        return code == "de" || code.hasPrefix("de-") || code.hasPrefix("de_") ? german : english
    }
}
