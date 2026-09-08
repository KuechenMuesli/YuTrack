import AuthenticationServices
import SwiftData
import SwiftUI

// Solange die Daten lokal liegen, ist die Anmeldung ein Angebot und keine Schranke: "Später" muss
// bleiben, bis die Daten wirklich am Konto haengen. Ein Pflicht-Login vor lokalen Daten sperrt im
// Fehlerfall den Nutzer aus seinen eigenen Buchungen aus, ohne irgendetwas zu schuetzen.
extension View {
    func appleSignInGate(controller: AppleSignInController, accent: Color) -> some View {
        modifier(AppleSignInGate(controller: controller, accent: accent))
    }
}

struct AppleSignInGate: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppleSignInGate.skippedKey) private var hasSkipped = false

    let controller: AppleSignInController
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

    let controller: AppleSignInController
    let accent: Color
    let onSkip: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 52))
                .foregroundStyle(accent)

            Text("Bei YuTrack anmelden")
                .font(.title3.weight(.semibold))

            Text("Die Anmeldung mit Apple übernimmt deinen Namen für geteilte Einkaufslisten und ist die Grundlage dafür, dass deine Daten später an deinem Konto hängen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            if let errorMessage = controller.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .ignoresSafeArea()
    }
}

struct AppleAccountSettingsSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppleSignInGate.skippedKey) private var hasSkipped = false

    let controller: AppleSignInController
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

                Button("Abmelden", role: .destructive) {
                    controller.signOut()
                    hasSkipped = true
                }
            } else {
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
