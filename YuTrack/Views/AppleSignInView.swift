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
private struct AppleSignInScreen: View {
    @Environment(\.colorScheme) private var colorScheme

    let controller: AccountController
    let accent: Color

    @State private var showingEmail = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    AppleSignInHeader(accent: accent)
                        .padding(.top, 48)
                        .padding(.bottom, 40)

                    VStack(spacing: 12) {
                        SignInWithAppleButton(.signIn) { request in
                            controller.prepareRequest(request)
                        } onCompletion: { result in
                            controller.handle(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        // Feste Hoehe, keine Untergrenze: der Knopf nimmt sich sonst den ganzen
                        // Platz, den die VStack uebrig hat.
                        .frame(height: 50)

                        Button {
                            controller.clearError()
                            showingEmail = true
                        } label: {
                            Text("Mit E-Mail fortfahren")
                                .font(.body.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.roundedRectangle(radius: 12))
                        .tint(.primary)
                    }
                    .frame(maxWidth: 320)

                    if let errorMessage = controller.errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                            .padding(.top, 16)
                    }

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
            .background(SignInBackground(accent: accent))
            .navigationDestination(isPresented: $showingEmail) {
                EmailSignInView(controller: controller)
            }
        }
    }
}

private struct AppleSignInHeader: View {
    let accent: Color

    var body: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 96, height: 96)
                .overlay {
                    Image(systemName: "checklist")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .shadow(color: accent.opacity(0.35), radius: 18, y: 10)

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

// Anmelden und Registrieren teilen sich die Felder -- der Unterschied ist genau ein Feld und die
// Beschriftung des Knopfes. Umgeschaltet wird unten im Text, nicht ueber einen Umschalter oben:
// wer hierher kommt, weiss meist schon, was er will.
private struct EmailSignInView: View {
    let controller: AccountController

    @State private var isRegistering = false
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @FocusState private var focus: Field?

    private enum Field {
        case email
        case password
        case name
    }

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        guard !controller.isWorking, trimmedEmail.contains("@"), password.count >= 6 else { return false }
        return !isRegistering || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                fields

                Button {
                    Task { await submit() }
                } label: {
                    Group {
                        if controller.isWorking {
                            ProgressView()
                        } else {
                            Text(isRegistering ? "Konto erstellen" : "Anmelden")
                                .font(.body.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .disabled(!canSubmit)

                if !isRegistering {
                    Button("Passwort vergessen") {
                        Task { await controller.sendPasswordReset(email: trimmedEmail) }
                    }
                    .font(.footnote)
                    .disabled(trimmedEmail.isEmpty || controller.isWorking)
                }

                messages

                Divider()
                    .padding(.vertical, 4)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controller.clearError()
                        isRegistering.toggle()
                        focus = isRegistering ? .name : .email
                    }
                } label: {
                    Text(isRegistering ? "Ich habe schon ein Konto" : "Noch kein Konto? Registrieren")
                        .font(.footnote)
                }
            }
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(isRegistering ? "Konto erstellen" : "Anmelden")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focus = .email }
    }

    @ViewBuilder
    private var fields: some View {
        if isRegistering {
            TextField("Name", text: $name)
                .textContentType(.name)
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .onSubmit { focus = .email }
                .inputFieldSurface()

            Text("Unter diesem Namen sehen dich andere in geteilten Einkaufslisten. Dein echter Name oder ein ausgedachter — beides geht.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        TextField("E-Mail", text: $email)
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: .email)
            .submitLabel(.next)
            .onSubmit { focus = .password }
            .inputFieldSurface()

        SecureField("Passwort", text: $password)
            .textContentType(isRegistering ? .newPassword : .password)
            .focused($focus, equals: .password)
            .submitLabel(.go)
            .onSubmit {
                guard canSubmit else { return }
                Task { await submit() }
            }
            .inputFieldSurface()
    }

    @ViewBuilder
    private var messages: some View {
        if let errorMessage = controller.errorMessage {
            Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(.red)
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
        if isRegistering {
            await controller.signUp(email: trimmedEmail, password: password, name: name)
        } else {
            await controller.signIn(email: trimmedEmail, password: password)
        }
        password = ""
    }
}
