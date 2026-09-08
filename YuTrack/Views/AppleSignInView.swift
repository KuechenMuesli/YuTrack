import AuthenticationServices
import SwiftData
import SwiftUI

// Solange die Daten lokal liegen, ist die Anmeldung ein Angebot und keine Schranke: "Später" muss
// bleiben, bis die Daten wirklich am Konto haengen. Ein Pflicht-Login vor lokalen Daten sperrt im
// Fehlerfall den Nutzer aus seinen eigenen Buchungen aus, ohne irgendetwas zu schuetzen.
extension View {
    func appleSignInGate(controller: AccountController, accent: Color) -> some View {
        modifier(AppleSignInGate(controller: controller, accent: accent))
    }
}

struct AppleSignInGate: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppleSignInGate.skippedKey) private var hasSkipped = false

    let controller: AccountController
    let accent: Color

    static var skippedKey: String { "appleSignInSkipped" }

    private var showsScreen: Bool {
        AppleSignInEntitlement.isActive && !controller.isSignedIn && !hasSkipped
    }

    func body(content: Content) -> some View {
        content
            .opacity(showsScreen ? 0 : 1)
            .accessibilityHidden(showsScreen)
            .allowsHitTesting(!showsScreen)
            .overlay {
                if showsScreen {
                    AppleSignInScreen(controller: controller, accent: accent) {
                        hasSkipped = true
                    }
                }
            }
            .task {
                await controller.refreshCredentialState()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { await controller.refreshCredentialState() }
            }
    }
}

private struct AppleSignInScreen: View {
    @Environment(\.colorScheme) private var colorScheme

    let controller: AccountController
    let accent: Color
    let onSkip: () -> Void

    var body: some View {
        ScrollView {
            content
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .ignoresSafeArea()
    }

    // Mit Tastatur und zwei Anmeldewegen passt der Inhalt nicht mehr sicher auf jeden Bildschirm
    // -- deshalb scrollbar statt fest zentriert.
    private var content: some View {
        VStack(spacing: 20) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 52))
                .foregroundStyle(accent)

            Text("Bei YuTrack anmelden")
                .font(.title3.weight(.semibold))

            Text("Die Anmeldung ist die Grundlage dafür, dass deine Daten an deinem Konto hängen und du Einkaufslisten teilen kannst.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            AccountCredentialsForm(controller: controller)
                .frame(maxWidth: 320)

            if let errorMessage = controller.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            if let infoMessage = controller.infoMessage {
                Text(infoMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            Text("oder")
                .font(.caption)
                .foregroundStyle(.secondary)

            SignInWithAppleButton(.signIn) { request in
                controller.prepareRequest(request)
            } onCompletion: { result in
                controller.handle(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            // Feste Hoehe, keine Untergrenze: der Knopf nimmt sich sonst den gesamten Platz, den
            // die VStack uebrig hat, und steht als weisse Flaeche ueber den halben Bildschirm.
            .frame(height: 50)
            .frame(maxWidth: 280)

            Button("Später anmelden", action: onSkip)
                .font(.subheadline)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// Anmelden und Registrieren teilen sich die Felder -- der Unterschied ist genau ein Feld und die
// Beschriftung des Knopfes. Zwei getrennte Masken waeren zweimal dasselbe.
struct AccountCredentialsForm: View {
    enum Mode: String, CaseIterable, Identifiable {
        case signIn
        case signUp

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .signIn: "Anmelden"
            case .signUp: "Registrieren"
            }
        }
    }

    let controller: AccountController

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        guard !controller.isWorking, trimmedEmail.contains("@"), password.count >= 6 else { return false }
        return mode == .signIn || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Modus", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            TextField("E-Mail", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .inputFieldSurface()

            SecureField("Passwort", text: $password)
                .textContentType(mode == .signIn ? .password : .newPassword)
                .inputFieldSurface()

            if mode == .signUp {
                TextField("Name", text: $name)
                    .textContentType(.name)
                    .inputFieldSurface()

                Text("Unter diesem Namen sehen dich andere in geteilten Einkaufslisten. Dein echter Name oder ein ausgedachter — beides geht.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                Task { await submit() }
            } label: {
                if controller.isWorking {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text(mode.title)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)

            if mode == .signIn {
                Button("Passwort vergessen") {
                    Task { await controller.sendPasswordReset(email: trimmedEmail) }
                }
                .font(.caption)
                .disabled(trimmedEmail.isEmpty || controller.isWorking)
            }
        }
    }

    private func submit() async {
        switch mode {
        case .signIn:
            await controller.signIn(email: trimmedEmail, password: password)
        case .signUp:
            await controller.signUp(email: trimmedEmail, password: password, name: name)
        }
        password = ""
    }
}

struct AppleAccountSettingsSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppleSignInGate.skippedKey) private var hasSkipped = false

    let controller: AccountController
    @Bindable var settings: UserSettings

    var body: some View {
        Section {
            if !AppleSignInEntitlement.isActive {
                Text("Die Anmeldung mit Apple ist für dieses Profil nicht freigeschaltet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let account = controller.account {
                LabeledContent("Name", value: account.displayName)

                if let email = account.email {
                    LabeledContent("E-Mail", value: email)
                }

                AccountDisplayNameRow(controller: controller)

                if account.email != nil {
                    AccountPasswordRow(controller: controller)
                }

                Button("Abmelden", role: .destructive) {
                    controller.signOut()
                    hasSkipped = true
                }
            } else {
                AccountCredentialsForm(controller: controller)

                SignInWithAppleButton(.signIn) { request in
                    controller.prepareRequest(request)
                } onCompletion: { result in
                    controller.handle(result)
                    hasSkipped = false
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 50)

                if let errorMessage = controller.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Konto")
        } footer: {
            Text("Deine Daten liegen weiterhin auf dem Gerät und in deiner iCloud. Die Anmeldung ist die Grundlage für ein Konto, an dem sie später hängen.")
        }
    }
}


// Der Name steht nach der Anmeldung schon da -- von Apple geliefert oder beim Registrieren
// eingegeben. Er muss nicht eindeutig sein, also gibt es hier keine Pruefung ausser: nicht leer.
private struct AccountDisplayNameRow: View {
    let controller: AccountController

    @State private var isEditing = false
    @State private var draft = ""

    var body: some View {
        if isEditing {
            HStack {
                TextField("Name", text: $draft)
                    .textContentType(.name)

                Button("Sichern") {
                    Task {
                        await controller.setDisplayName(draft)
                        isEditing = false
                    }
                }
                .disabled(controller.isWorking || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            LabeledContent("Angezeigter Name") {
                Button {
                    draft = controller.displayName ?? controller.account?.fullName ?? ""
                    isEditing = true
                } label: {
                    Text(verbatim: controller.displayName ?? controller.account?.fullName ?? String(localized: "Nicht gesetzt"))
                }
                .buttonStyle(.plain)
            }
        }
    }
}


// Nur fuer Konten mit E-Mail: wer sich mit Apple anmeldet, hat bei uns gar kein Passwort.
private struct AccountPasswordRow: View {
    let controller: AccountController

    @State private var isEditing = false
    @State private var draft = ""

    var body: some View {
        if isEditing {
            HStack {
                SecureField("Neues Passwort", text: $draft)
                    .textContentType(.newPassword)

                Button("Sichern") {
                    Task {
                        await controller.updatePassword(draft)
                        draft = ""
                        isEditing = false
                    }
                }
                .disabled(controller.isWorking || draft.count < 6)
            }
        } else {
            Button("Passwort ändern") {
                draft = ""
                isEditing = true
            }
        }
    }
}
