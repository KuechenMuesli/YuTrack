import SwiftUI

// Der Weg in eine fremde Liste oder Gruppe: sechs Ziffern oder ein eingefuegter Link. Eine
// Sektion fuer beide Blaetter, damit Beitreten ueberall gleich aussieht und sich gleich verhaelt
// -- Zifferntastatur, Einfuegen-Knopf fuer den Link, Hinweis bei einem Einfuegen ohne Code, und
// der Versuch von selbst, sobald die sechste Ziffer steht.
struct InviteCodeJoinSection: View {
    let header: LocalizedStringResource
    let footer: LocalizedStringResource
    let joinTitle: LocalizedStringResource
    let isJoining: Bool
    var isAvailable = true
    let onJoin: (_ code: String, _ silently: Bool) -> Void

    @State private var input = ""
    @State private var pasteFailed = false
    @State private var autoAttemptedCode: String?

    private var code: String? { InviteCode.extract(from: input) }

    var body: some View {
        Section {
            HStack {
                TextField("Sechsstelliger Code", text: fieldText)
                    .keyboardType(.numberPad)
                    .font(.system(.body, design: .rounded))
                    .monospacedDigit()
                    .onSubmit(joinNow)

                PasteButton(payloadType: String.self) { strings in
                    paste(strings.first)
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }

            if pasteFailed {
                Label("Das ergibt keinen Code. Sechs Ziffern oder ein Einladungslink.", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button(action: joinNow) {
                if isJoining {
                    ProgressView()
                } else {
                    Label(joinTitle, systemImage: "person.badge.plus")
                }
            }
            .disabled(isJoining || code == nil || !isAvailable)
        } header: {
            Text(header)
        } footer: {
            Text(footer)
        }
        // Geht der stille Versuch schief, bleibt die Maske stehen und sagt nichts: wer gerade
        // tippt, hat sich vielleicht nur vertippt, und ein Fehler mitten in der Eingabe waere im
        // Weg. Erst der Knopf meldet einen Fehler.
        .onChange(of: input) { _, _ in
            pasteFailed = false
            guard let code, code != autoAttemptedCode else { return }
            autoAttemptedCode = code
            onJoin(code, true)
        }
    }

    private var fieldText: Binding<String> {
        Binding(
            get: { InviteCode.spaced(input) },
            set: { input = InviteCode.digits(from: $0) }
        )
    }

    private func paste(_ text: String?) {
        guard let text, let code = InviteCode.extract(from: text) else {
            pasteFailed = true
            return
        }
        pasteFailed = false
        input = code
    }

    private func joinNow() {
        guard let code else { return }
        onJoin(code, false)
    }
}
