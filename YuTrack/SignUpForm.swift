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

    enum Stage: Equatable {
        case password
        case repeatPassword
        case name
        case ready
    }

    static func stage(password: String, repeatPassword: String, name: String) -> Stage {
        guard password.count >= minimumPasswordLength else { return .password }
        guard repeatPassword == password else { return .repeatPassword }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .name }
        return .ready
    }

    static func showsRepeatPassword(_ stage: Stage) -> Bool {
        stage != .password
    }

    static func showsName(_ stage: Stage) -> Bool {
        stage == .name || stage == .ready
    }

    // Gewarnt wird erst, wenn die Wiederholung wirklich abweicht -- nicht, solange sie nur noch
    // nicht fertig ist. Waehrend des richtigen Tippens ist sie immer ein Anfang des Passworts;
    // eine Warnung dabei ist keine Hilfe, sondern ein Vorwurf bei jedem Zeichen.
    static func showsMismatch(password: String, repeatPassword: String) -> Bool {
        guard !repeatPassword.isEmpty, repeatPassword != password else { return false }
        return !password.hasPrefix(repeatPassword)
    }
}
