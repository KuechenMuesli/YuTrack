import Foundation

// Der Weg zum Konto entsteht Feld fuer Feld: Adresse, Passwort, Passwort wiederholen, Name. Jedes
// erscheint erst, wenn das davor steht -- wer registriert, sieht immer genau einen naechsten
// Schritt statt eines Formulars, das ihn abfragt.
//
// Rein und deshalb isoliert pruefbar: welches Feld sichtbar ist und wann der Knopf angeht, sind
// vier Regeln, die zusammenpassen muessen.
nonisolated enum SignUpForm {
    // Dieselbe Grenze wie `minimum_password_length` in der Serverkonfiguration. Weichen sie ab,
    // laesst die App etwas zu, das der Server abweist.
    static let minimumPasswordLength = 6

    // Zwei Schritte, nicht ein Formular: erst das Passwort samt Wiederholung, dann auf einem
    // eigenen Bildschirm der Name. Wer registriert, beantwortet damit immer genau eine Frage.
    enum CredentialsStage: Equatable {
        case password
        case repeatPassword
        case ready
    }

    static func credentialsStage(password: String, repeatPassword: String) -> CredentialsStage {
        guard password.count >= minimumPasswordLength else { return .password }
        guard repeatPassword == password else { return .repeatPassword }
        return .ready
    }

    static func showsRepeatPassword(_ stage: CredentialsStage) -> Bool {
        stage != .password
    }

    // Wie weit der Weg zum Konto ist. Vier Marken: Passwort, Wiederholung, Name, fertig -- die
    // Adresse liegt bereits hinter dem Nutzer, wenn dieser Weg beginnt.
    enum Step: Int, CaseIterable {
        case password = 1
        case repeatPassword = 2
        case name = 3
        case done = 4
    }

    static func progress(_ step: Step) -> Double {
        Double(step.rawValue) / Double(Step.allCases.count)
    }

    static func isNameValid(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func showsMismatch(password: String, repeatPassword: String) -> Bool {
        guard !repeatPassword.isEmpty, repeatPassword != password else { return false }
        return !password.hasPrefix(repeatPassword)
    }
}
