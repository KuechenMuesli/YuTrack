import AuthenticationServices
import SwiftData
import SwiftUI

// Ohne Anmeldung geht nichts mehr: sobald Daten am Konto haengen, waere ein "Später" die Tuer,
// hinter der man die Daten eines anderen Kontos vor sich haette. Ausgenommen bleibt der Fall, dass
// die Berechtigung im Profil fehlt -- dann gaebe es keinen Weg hinein, und die App waere zu.
extension View {
    func appleSignInGate(controller: AccountController, accent: Color) -> some View {
        modifier(AppleSignInGate(controller: controller, accent: accent))
    }
}

struct AppleSignInGate: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    let controller: AccountController
    let accent: Color

    private var showsScreen: Bool {
        AppleSignInEntitlement.isActive && !controller.isSignedIn
    }

    func body(content: Content) -> some View {
        content
            .opacity(showsScreen ? 0 : 1)
            .accessibilityHidden(showsScreen)
            .allowsHitTesting(!showsScreen)
            .overlay {
                if showsScreen {
                    AppleSignInScreen(controller: controller, accent: accent)
                }
            }
            .task {
                await controller.refreshCredentialState()
                // Der Name steht im Profil auf dem Server, nicht im Geraet: ohne dieses Laden
                // stuende nach jedem Neustart "Nicht gesetzt" da, obwohl er laengst vergeben ist.
                await controller.publishProfile()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { await controller.refreshCredentialState() }
            }
    }
}

// Zwei Schritte statt einem Formular: zuerst die Wahl des Weges, dann -- nur wenn es E-Mail sein
// soll -- die Felder. Vorher standen Umschalter, drei Felder, zwei Knoepfe und der Apple-Knopf
// gleichzeitig auf einem Bildschirm; der haeufigste Fall ist aber ein einziger Tipp.
// Drei Schritte statt eines Formulars: Weg waehlen, Adresse nennen, Passwort. Vorher standen
// Umschalter, drei Felder und zwei Knoepfe gleichzeitig da -- der haeufigste Fall ist aber ein
// einziger Tipp auf den Apple-Knopf.
private struct AppleSignInScreen: View {
    @Environment(\.colorScheme) private var colorScheme

    let controller: AccountController
    let accent: Color

    @State private var email = ""
    @State private var pendingStep: EmailStep?
    @State private var isChecking = false
    @State private var isJoining = false
    @FocusState private var isEmailFocused: Bool

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    AppleSignInHeader()
                        .padding(.top, 40)
                        .padding(.bottom, 36)

                    VStack(spacing: 14) {
                        SignInWithAppleButton(.signIn) { request in
                            controller.prepareRequest(request)
                        } onCompletion: { result in
                            controller.handle(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        // Feste Hoehe, keine Untergrenze: der Knopf nimmt sich sonst den ganzen
                        // Platz, den die VStack uebrig hat. Die Kapselform ist dieselbe wie bei
                        // den Feldern -- eckige Knoepfe neben runden Feldern sehen aus wie zwei
                        // verschiedene Apps.
                        .frame(height: SignInMetrics.controlHeight)
                        .clipShape(Capsule())

                        Divider()
                            .padding(.vertical, 6)

                        TextField("E-Mail", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($isEmailFocused)
                            .submitLabel(.next)
                            .onSubmit { continueWithEmail() }
                            .frame(height: SignInMetrics.fieldContentHeight)
                            .inputFieldSurface()

                        Button(action: continueWithEmail) {
                            Group {
                                if isChecking {
                                    ProgressView()
                                } else {
                                    Text("Mit E-Mail fortfahren")
                                        .font(.body.weight(.semibold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .tint(accent)
                        .disabled(!EmailAddress.isValid(trimmedEmail) || isChecking)
                    }
                    .frame(maxWidth: 320)

                    if let errorMessage = controller.errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.standard.destructiveColor)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                            .padding(.top, 16)
                    }

                    // Der zweite Weg hinein: wer eingeladen wurde, soll die Liste benutzen
                    // koennen, ohne sich anzumelden. Er steht bewusst unter der Anmeldung und
                    // nicht daneben -- der haeufige Fall ist immer noch das eigene Konto.
                    Button {
                        controller.clearError()
                        isJoining = true
                    } label: {
                        Text("Mit Einladungscode beitreten")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .padding(.top, 24)

                    Text("Deine Listen, Buchungen und Mahlzeiten hängen an diesem Konto — auf jedem Gerät, auf dem du dich anmeldest.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                        .padding(.top, 28)
                        .padding(.bottom, 32)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(SignInBackground(accent: accent))
            .navigationDestination(item: $pendingStep) { step in
                EmailPasswordView(controller: controller, step: step, accent: accent)
            }
            .sheet(isPresented: $isJoining) {
                GuestJoinView(controller: controller, accent: accent)
            }
        }
    }

    // Der Server weiss, ob es die Adresse gibt -- danach steht fest, ob als naechstes ein
    // Passwort oder ein neues Konto gefragt ist. Antwortet er nicht, entscheidet der Nutzer.
    private func continueWithEmail() {
        guard EmailAddress.isValid(trimmedEmail), !isChecking else { return }
        isEmailFocused = false
        controller.clearError()

        let address = trimmedEmail
        Task {
            isChecking = true
            defer { isChecking = false }
            let knownAccount = await controller.accountExists(email: address)
            pendingStep = EmailStep(email: address, knownAccount: knownAccount)
        }
    }
}

private struct AppleSignInHeader: View {
    var body: some View {
        VStack(spacing: 16) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)

            VStack(spacing: 6) {
                Text(verbatim: "YuTrack")
                    .font(.largeTitle.weight(.bold))

                Text("Einkauf, Finanzen und Kalorien an einem Ort.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// Ein ruhiger Verlauf statt der grauen Flaeche: der Akzent der App taucht schon vor der Anmeldung
// auf, bleibt aber weit genug im Hintergrund, dass die Knoepfe die Aufmerksamkeit behalten.
private struct SignInBackground: View {
    let accent: Color

    var body: some View {
        LinearGradient(
            colors: [accent.opacity(0.16), Color(uiColor: .systemGroupedBackground)],
            startPoint: .top,
            endPoint: .center
        )
        .background(Color(uiColor: .systemGroupedBackground))
        .ignoresSafeArea()
    }
}

// Anmelden und Registrieren trennen sich hier, nicht schon auf dem ersten Bildschirm: bis zur
// Adresse ist der Weg derselbe. Welcher von beiden gemeint ist, sagt der Nutzer -- der Server
// verraet es nicht, und das ist Absicht: eine Auskunft "diese Adresse hat ein Konto" beantwortet
// dieselbe Frage auch dem, der fremde Adressen durchprobiert.
// Drei Schritte statt eines Formulars: Passwort samt Wiederholung, dann der Name, und wenn der
// Server eine Bestaetigung verlangt, zuletzt nur noch die Nachricht. Ein Passwortfeld auf dem
// Bestaetigungsschirm ergaebe nichts -- dort ist nichts mehr einzugeben.
private struct EmailPasswordView: View {
    let controller: AccountController
    let step: EmailStep
    let accent: Color

    private enum Page {
        case credentials
        case name
        case confirmation
    }

    @State private var isRegistering: Bool
    @State private var page: Page = .credentials
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var name = ""
    @FocusState private var focus: Field?

    init(controller: AccountController, step: EmailStep, accent: Color) {
        self.controller = controller
        self.step = step
        self.accent = accent
        _isRegistering = State(initialValue: step.knownAccount == false)
    }

    private var email: String { step.email }

    private enum Field {
        case password
        case repeatPassword
        case name
    }

    private var credentialsStage: SignUpForm.CredentialsStage {
        SignUpForm.credentialsStage(password: password, repeatPassword: repeatPassword)
    }

    private var signUpStep: SignUpForm.Step {
        switch page {
        case .confirmation: .done
        case .name: .name
        case .credentials: SignUpForm.showsRepeatPassword(credentialsStage) ? .repeatPassword : .password
        }
    }

    private var canContinue: Bool {
        guard !controller.isWorking else { return false }
        switch page {
        case .credentials:
            guard isRegistering else { return password.count >= SignUpForm.minimumPasswordLength }
            return credentialsStage == .ready
        case .name:
            return SignUpForm.isNameValid(name)
        case .confirmation:
            return false
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(email)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                switch page {
                case .credentials: credentialsPage
                case .name: namePage
                case .confirmation: confirmationPage
                }
            }
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .padding(24)
            .animation(.easeInOut(duration: 0.2), value: credentialsStage)
            .animation(.easeInOut(duration: 0.2), value: page)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        // Ueber dem Inhalt und nicht darin: mit offener Tastatur waere sie sonst weggescrollt,
        // und gerade dann will man wissen, wie viel noch kommt.
        .safeAreaInset(edge: .top, spacing: 0) { progressBar }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focus = .password }
    }

    @ViewBuilder
    private var progressBar: some View {
        if isRegistering {
            ProgressView(value: SignUpForm.progress(signUpStep))
                .progressViewStyle(.linear)
                .tint(accent)
                .animation(.easeInOut(duration: 0.25), value: signUpStep)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .background(.bar)
                .accessibilityLabel(Text("Schritt \(signUpStep.rawValue) von \(SignUpForm.Step.allCases.count)"))
        }
    }

    private var title: LocalizedStringKey {
        switch page {
        case .credentials: isRegistering ? "Konto erstellen" : "Anmelden"
        case .name: "Wie heißt du?"
        case .confirmation: "E-Mail bestätigen"
        }
    }

    @ViewBuilder
    private var credentialsPage: some View {
        SecureField(isRegistering ? "Passwort festlegen" : "Passwort", text: $password)
            .textContentType(isRegistering ? .newPassword : .password)
            .focused($focus, equals: .password)
            .submitLabel(isRegistering ? .next : .go)
            .onSubmit {
                guard isRegistering else {
                    if canContinue { Task { await submit() } }
                    return
                }
                focus = .repeatPassword
            }
            .frame(height: SignInMetrics.fieldContentHeight)
            .inputFieldSurface()

        // Erst wenn das Passwort lang genug ist: wer registriert, sieht immer genau einen
        // naechsten Schritt statt eines Formulars, das ihn abfragt.
        if isRegistering, SignUpForm.showsRepeatPassword(credentialsStage) {
            SecureField("Passwort wiederholen", text: $repeatPassword)
                .textContentType(.newPassword)
                .focused($focus, equals: .repeatPassword)
                .submitLabel(.next)
                .onSubmit { advance() }
                .frame(height: SignInMetrics.fieldContentHeight)
                .inputFieldSurface()
                .transition(.opacity.combined(with: .move(edge: .top)))

            if SignUpForm.showsMismatch(password: password, repeatPassword: repeatPassword) {
                Text("Die beiden Passwörter sind nicht gleich.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.standard.destructiveColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        primaryButton(isRegistering ? "Weiter" : "Anmelden") {
            if isRegistering {
                advance()
            } else {
                Task { await submit() }
            }
        }

        if !isRegistering {
            Button("Passwort vergessen") {
                Task { await controller.sendPasswordReset(email: email) }
            }
            .font(.footnote)
            .disabled(controller.isWorking)
        }

        messages

        // Nur wenn der Server nicht geantwortet hat: sonst steht der Modus fest, und ein
        // Umschalter daneben stellt ihn wieder in Frage.
        if step.knownAccount == nil {
            Divider()
                .padding(.vertical, 4)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    controller.clearError()
                    isRegistering.toggle()
                    repeatPassword = ""
                    name = ""
                    focus = .password
                }
            } label: {
                Text(isRegistering ? "Ich habe schon ein Konto" : "Noch kein Konto? Mit dieser Adresse registrieren")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    private var namePage: some View {
        TextField("Name", text: $name)
            .textContentType(.name)
            .focused($focus, equals: .name)
            .submitLabel(.go)
            .onSubmit {
                guard canContinue else { return }
                Task { await submit() }
            }
            .frame(height: SignInMetrics.fieldContentHeight)
            .inputFieldSurface()

        Text("Unter diesem Namen sehen dich andere in geteilten Einkaufslisten. Dein echter Name oder ein ausgedachter — beides geht.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

        primaryButton("Konto erstellen") {
            Task { await submit() }
        }

        Button("Zurück") {
            withAnimation(.easeInOut(duration: 0.2)) {
                page = .credentials
                focus = .password
            }
        }
        .font(.footnote)
        .disabled(controller.isWorking)

        messages
    }

    // Hier ist nichts mehr einzugeben -- deshalb steht hier auch nichts mehr, worin sich etwas
    // eingeben liesse.
    @ViewBuilder
    private var confirmationPage: some View {
        Text("Wir haben dir eine Mail geschickt. Öffne den Link darin, dann kannst du dich anmelden.")
            .font(.body)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

        primaryButton("Zur Anmeldung") {
            withAnimation(.easeInOut(duration: 0.2)) {
                controller.clearError()
                isRegistering = false
                page = .credentials
                password = ""
                repeatPassword = ""
                focus = .password
            }
        }
    }

    private func primaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if controller.isWorking {
                    ProgressView()
                } else {
                    Text(title)
                        .font(.body.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(accent)
        .disabled(page == .confirmation ? controller.isWorking : !canContinue)
    }

    private func advance() {
        guard credentialsStage == .ready else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            controller.clearError()
            page = .name
            focus = .name
        }
    }

    @ViewBuilder
    private var messages: some View {
        if let errorMessage = controller.errorMessage {
            Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(AppTheme.standard.destructiveColor)
                .multilineTextAlignment(.center)
        }

        if let infoMessage = controller.infoMessage {
            Text(infoMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func submit() async {
        focus = nil
        guard isRegistering else {
            await controller.signIn(email: email, password: password)
            password = ""
            return
        }

        switch await controller.signUp(email: email, password: password, name: name) {
        case .confirmationRequired:
            withAnimation(.easeInOut(duration: 0.2)) { page = .confirmation }
            password = ""
            repeatPassword = ""
        case .signedIn:
            password = ""
            repeatPassword = ""
        case .failed:
            break
        }
    }
}

// Reine Logik, damit sie sich einzeln pruefen laesst: der Knopf bleibt aus, solange die Adresse
// offensichtlich unvollstaendig ist -- ein Versuch mit "paul@" kostet sonst einen Serverlauf und
// eine Fehlermeldung, die nichts erklaert.
nonisolated struct EmailStep: Identifiable, Hashable {
    let email: String
    // `nil` heisst: der Server hat nicht geantwortet.
    let knownAccount: Bool?

    var id: String { email }
}

nonisolated enum SignInMetrics {
    // Die Felder hier stehen einzeln und tragen den Bildschirm, nicht wie in der Eingabeleiste
    // gedraengt neben Knoepfen. Mit dieser Zeilenhoehe kommen sie samt Polsterung auf dieselben
    // 50 Punkte wie die Knoepfe darunter.
    static let fieldContentHeight: CGFloat = 30

    // Die Hoehe des Apple-Knopfes. Die eigenen Knoepfe bekommen sie nicht als Rahmen, sondern
    // ueber `controlSize(.large)`: `borderedProminent` legt seine Polsterung **um** den Rahmen,
    // eine gesetzte Hoehe von 50 ergibt also einen Knopf von ueber 70 Punkten.
    static let controlHeight: CGFloat = 50
}

nonisolated enum EmailAddress {
    static func isValid(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), trimmed.count >= 6 else { return false }

        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }

        let host = parts[1]
        guard let dot = host.lastIndex(of: "."), dot != host.startIndex else { return false }
        return host[host.index(after: dot)...].count >= 2
    }
}

// Beitreten, ohne sich anzumelden. Zwei Felder auf einem Blatt statt zweier Schritte: der Code
// steht auf dem Handy des anderen, der Name ist eine Zeile -- ein zweiter Bildschirm dazwischen
// waere ein Tap ohne Gewinn.
//
// Nach dem Namen wird hier **gefragt** und er wird nicht abgeleitet: es gibt keine Adresse, aus
// der sich einer ableiten liesse, und "Gast" an jeder Zeile der geteilten Liste sagt niemandem,
// wer etwas aufgeschrieben hat.
private struct GuestJoinView: View {
    @Environment(\.dismiss) private var dismiss

    @Environment(\.modelContext) private var modelContext

    let controller: AccountController
    let accent: Color

    @State private var code = ""
    @State private var name = ""
    @State private var isJoining = false
    @FocusState private var isCodeFocused: Bool

    private var canJoin: Bool {
        InviteCode.extract(from: code) != nil
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isJoining
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Einladungscode", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($isCodeFocused)

                    TextField("Dein Name", text: $name)
                        .textContentType(.name)
                        .submitLabel(.go)
                        .onSubmit(join)
                } footer: {
                    Text("Der Code steht bei der Person, die dich einlädt, unter „Freigabe verwalten“. Du kannst den Link auch einfach hier einfügen.")
                }

                Section {
                    Button(action: join) {
                        HStack {
                            if isJoining { ProgressView() }
                            Text("Beitreten")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!canJoin)
                } footer: {
                    Text("Du kommst ohne Anmeldung in die Liste. Finanzen und Kalorien brauchen ein Konto – das lässt sich später jederzeit aus dem Profil heraus anlegen, ohne dass etwas verloren geht.")
                }

                if let errorMessage = controller.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.standard.destructiveColor)
                    }
                }
            }
            .navigationTitle("Beitreten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .onAppear { isCodeFocused = true }
        }
    }

    private func join() {
        guard canJoin else { return }
        Task {
            isJoining = true
            defer { isJoining = false }
            // Der Anmeldeschirm verschwindet von selbst, sobald eine Sitzung steht -- er haengt
            // am Zustand des Controllers. Geschlossen wird hier nur der Erfolgsfall, sonst bliebe
            // die Meldung ungelesen.
            if await controller.joinAsGuest(inviteCode: code, name: name, in: modelContext) != nil {
                dismiss()
            }
        }
    }
}
