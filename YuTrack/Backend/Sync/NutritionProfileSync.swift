import Foundation

// Die Entscheidung fuer das Koerperprofil -- rein und per `swift` pruefbar. Ein einzelner
// Datensatz, deshalb kein Planer ueber Kennungen, aber dieselben drei Staende: hier, dort, und der
// zuletzt geeinigte.
//
// **Ein unvollstaendiges Profil wird nie ueber ein vollstaendiges geschoben.** Das war der
// Schadensweg: ein Geraet ohne Profil rechnete den Rueckfallwert und trug ihn als Tagesziel in die
// gemeinsame Historie ein. Umgekehrt darf sich ein leeres Geraet das vorhandene Profil holen.
nonisolated enum NutritionProfileSync {
    enum Decision: Equatable {
        case push
        case apply
        case nothing
    }

    static func decide(
        local: String,
        localIsComplete: Bool,
        remote: String?,
        remoteIsComplete: Bool,
        known: String?
    ) -> Decision {
        guard let remote else {
            return localIsComplete ? .push : .nothing
        }

        if local == remote { return .nothing }

        if remoteIsComplete, !localIsComplete { return .apply }
        if localIsComplete, !remoteIsComplete { return .push }

        // Beide vollstaendig und verschieden: wer sich seit dem geeinigten Stand geaendert hat,
        // gewinnt. Haben sich beide geaendert, gewinnt der Server -- die einzige Regel, die auf
        // allen Geraeten gleich ausfaellt.
        guard let known else { return .apply }
        if remote != known { return .apply }
        if local != known { return .push }
        return .nothing
    }
}
