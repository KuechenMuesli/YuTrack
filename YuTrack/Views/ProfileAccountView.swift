import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct ProfilePhotoCropRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let sourceData: Data?
}

nonisolated enum ProfilePhoto {
    static let croppingEdge: CGFloat = 1200

    static func downscaled(_ image: UIImage) -> UIImage {
        let longestEdge = max(image.size.width, image.size.height)
        guard longestEdge > croppingEdge else { return image }

        let scale = croppingEdge / longestEdge
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

struct ProfileAccountView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme

    let controller: AccountController
    @Bindable var settings: UserSettings
    @Binding var pendingCrop: ProfilePhotoCropRequest?

    @State private var showingPhotoOptions = false
    @State private var isChoosingFromLibrary = false
    @State private var isTakingPhoto = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isPreparingPhoto = false
    @State private var pendingSignOutFailure: String?
    @State private var showingDeleteConfirmation = false
    @State private var deletionFailure: String?
    @State private var isSigningOut = false
    @State private var photoError: String?

    private var effectiveSlot: Int {
        settings.shareAvatarColorSlot ?? ShoppingParticipantColorSlot.pickableSlots[0]
    }

    private var hasPhoto: Bool { settings.shareAvatarPhotoData != nil }

    private var email: String? {
        controller.accountEmail ?? controller.account?.email
    }

    var body: some View {
        Form {
            Section {
                photoHeader
            }
            .listRowBackground(Color.clear)

            Section {
                NavigationLink {
                    ProfileNameEditor(settings: settings)
                } label: {
                    LabeledContent("Name", value: settings.shareDisplayNameForAvatar ?? String(localized: "Nicht gesetzt"))
                }

                LabeledContent("E-Mail", value: email ?? String(localized: "Unbekannt"))
            }

            Section {
                colorGrid
            } header: {
                Text("Farbe")
            } footer: {
                Text("Ohne Bild erscheinst du in geteilten Listen mit deinen Initialen in dieser Farbe.")
            }

            // Das Gastkonto steht oberhalb von Passwort und Abmelden: es ist der einzige Punkt
            // auf diesem Blatt, an dem etwas zu tun ist.
            if controller.isGuest {
                Section {
                    NavigationLink("Konto sichern") {
                        GuestUpgradeView(controller: controller)
                    }
                } header: {
                    Text("Gastkonto")
                } footer: {
                    Text("Du bist ohne Anmeldung beigetreten. Ohne Konto sind deine Daten nur auf diesem Gerät – geht es verloren, ist auch der Zugang zu den geteilten Listen weg. Beim Sichern bleibt alles erhalten, was du bisher angelegt hast.")
                }
            }

            if controller.canChangePassword && !controller.isGuest {
                Section {
                    NavigationLink("Passwort ändern") {
                        PasswordChangeView(controller: controller)
                    }
                }
            }

            Section {
                // Vor dem Abmelden laufen drei vollstaendige Abgleiche -- das dauert, und ohne
                // Anzeige sieht es aus, als sei der Druck ins Leere gegangen.
                Button {
                    signOutAfterUploading()
                } label: {
                    HStack {
                        Text("Abmelden")
                            .foregroundStyle(isSigningOut ? Color.secondary : AppTheme.standard.destructiveColor)
                        Spacer()
                        if isSigningOut {
                            ProgressView()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSigningOut)
            } footer: {
                if isSigningOut {
                    Text("Deine Änderungen werden hochgeladen …")
                }
            }

            Section {
                DestructiveRowButton(title: "Account löschen") {
                    showingDeleteConfirmation = true
                }
                .disabled(controller.isWorking)
            } footer: {
                Text("Dein Konto und alle Daten auf dem Server werden dauerhaft gelöscht.")
            }
        }
        .navigationTitle("Profil & Account")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.refreshAccountDetails()
        }
        .confirmationDialog("Profilbild", isPresented: $showingPhotoOptions, titleVisibility: .hidden) {
            if CameraPhotoPicker.isAvailable {
                Button("Foto aufnehmen") { isTakingPhoto = true }
            }
            Button("Foto auswählen") { isChoosingFromLibrary = true }
            if hasPhoto {
                Button("Ausschnitt ändern") { startCroppingCurrentPhoto() }
                Button("Foto entfernen", role: .destructive) {
                    settings.shareAvatarPhotoData = nil
                    settings.shareAvatarSourcePhotoData = nil
                }
            }
            Button("Abbrechen", role: .cancel) { }
        }
        .photosPicker(
            isPresented: $isChoosingFromLibrary,
            selection: $selectedPhoto,
            matching: .images,
            photoLibrary: .shared()
        )
        .fullScreenCover(isPresented: $isTakingPhoto) {
            // Vorn, weil man sich selbst fotografiert. Ist keine vordere Kamera da, nimmt der
            // Picker die vorhandene.
            CameraPhotoPicker(cameraDevice: .front) { data in
                isTakingPhoto = false
                prepareCrop(from: data)
            } onCancel: {
                isTakingPhoto = false
            }
            .ignoresSafeArea()
        }
        .onChange(of: selectedPhoto) { _, photo in
            guard let photo else { return }
            isPreparingPhoto = true
            Task {
                // Die Auswahl bleibt stehen, bis das Bild da ist: ein Foto aus iCloud wird
                // waehrenddessen erst geladen, und der Bildwaehler darf dabei nicht schon
                // aufgeraeumt haben.
                defer {
                    isPreparingPhoto = false
                    selectedPhoto = nil
                }
                do {
                    prepareCrop(from: try await PhotoImport.data(from: photo))
                } catch {
                    photoError = error.localizedDescription
                }
            }
        }
        .alert(
            "Foto nicht geladen",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("OK", role: .cancel) { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
        .alert(
            "Nicht alles konnte hochgeladen werden",
            isPresented: Binding(get: { pendingSignOutFailure != nil }, set: { if !$0 { pendingSignOutFailure = nil } })
        ) {
            Button("Abbrechen", role: .cancel) { pendingSignOutFailure = nil }
            Button("Trotzdem abmelden", role: .destructive) {
                pendingSignOutFailure = nil
                controller.signOut()
            }
        } message: {
            Text("\(pendingSignOutFailure ?? "")\n\nÄnderungen, die noch nicht auf dem Server stehen, gehen verloren, sobald sich jemand anderes anmeldet.")
        }
        .alert("Account wirklich löschen?", isPresented: $showingDeleteConfirmation) {
            Button("Account löschen", role: .destructive) {
                Task {
                    let files = AccountFileCleanup.files(
                        in: modelContext,
                        userID: ShoppingMemberDirectory.shared.currentUserID
                    )
                    guard await controller.deleteAccount(removing: files) else {
                        // Ohne diesen Weg bliebe ein gescheitertes Loeschen stumm: die Meldung
                        // steht weiter unten im Formular, wo nach dem Dialog niemand hinsieht.
                        deletionFailure = controller.errorMessage
                            ?? String(localized: "Der Account konnte nicht gelöscht werden.")
                        return
                    }
                    AccountScope.clearAfterAccountDeletion(in: modelContext)
                    controller.signOut()
                }
            }
            Button("Abbrechen", role: .cancel) { }
        } message: {
            Text("Listen, Buchungen, Belege und Mahlzeiten werden endgültig gelöscht. Das lässt sich nicht rückgängig machen.")
        }
        .alert("Löschen nicht möglich", isPresented: deletionFailureBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionFailure ?? "")
        }
    }

    private var deletionFailureBinding: Binding<Bool> {
        Binding(get: { deletionFailure != nil }, set: { if !$0 { deletionFailure = nil } })
    }

    private var photoHeader: some View {
        VStack(spacing: 10) {
            Button {
                if hasPhoto {
                    startCroppingCurrentPhoto()
                } else {
                    showingPhotoOptions = true
                }
            } label: {
                ShoppingParticipantAvatar(
                    displayName: settings.shareDisplayNameForAvatar ?? String(localized: "Du"),
                    identityKey: "me",
                    colorSlot: effectiveSlot,
                    photoData: settings.shareAvatarPhotoData,
                    diameter: 140
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profilbild")

            if isPreparingPhoto {
                ProgressView()
            } else {
                Button(hasPhoto ? "Bild bearbeiten" : "Bild hinzufügen") {
                    showingPhotoOptions = true
                }
                .font(.headline)
                .foregroundStyle(theme.primaryAccent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var colorGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
            ForEach(ShoppingParticipantColorSlot.pickableSlots, id: \.self) { slot in
                Button {
                    settings.shareAvatarColorSlot = slot
                } label: {
                    Circle()
                        .fill(ShoppingParticipantColorSlot.color(forSlot: slot, anchorHue: settings.theme.primaryAccent.categoryPaletteHue))
                        .frame(width: 30, height: 30)
                        .overlay {
                            if slot == effectiveSlot {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    // Zugeschnitten wird aus dem ungeschnittenen Bild, solange es eines gibt: aus dem fertigen
    // Quadrat liesse sich nur noch enger hineinzoomen, nie wieder heraus.
    private func startCroppingCurrentPhoto() {
        let source = settings.shareAvatarSourcePhotoData ?? settings.shareAvatarPhotoData
        guard let source, let image = UIImage(data: source) else { return }
        pendingCrop = ProfilePhotoCropRequest(image: image, sourceData: source)
    }

    private func prepareCrop(from data: Data) {
        guard let image = UIImage(data: data) else { return }
        let downscaled = ProfilePhoto.downscaled(image)
        let sourceData = downscaled.jpegData(compressionQuality: 0.9) ?? data
        pendingCrop = ProfilePhotoCropRequest(image: downscaled, sourceData: sourceData)
    }

    private func signOutAfterUploading() {
        guard !isSigningOut else { return }
        isSigningOut = true

        Task {
            await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
            await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
            await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)

            let failures = [
                ShoppingSyncEngine.shared.lastFailure,
                FinanceSyncEngine.shared.lastFailure,
                NutritionSyncEngine.shared.lastFailure
            ].compactMap { $0 }

            guard let failure = failures.first else {
                // Nicht zurueckgesetzt: die Anzeige laeuft weiter, bis der Anmeldeschirm
                // uebernimmt -- ein Knopf, der zwischendurch wieder ansprechbar aussieht, laedt
                // zu einem zweiten Druck ein.
                controller.signOut()
                return
            }
            isSigningOut = false
            pendingSignOutFailure = failure
        }
    }
}

private struct ProfileNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: UserSettings

    @FocusState private var isFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Name", text: Binding(
                    get: { settings.shareDisplayName ?? "" },
                    set: { settings.shareDisplayName = $0.nilIfEmpty }
                ))
                .textContentType(.name)
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit { dismiss() }
            } footer: {
                Text("Unter diesem Namen sehen dich andere in geteilten Listen. Er muss nicht eindeutig sein.")
            }
        }
        .navigationTitle("Name")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { isFocused = true }
    }
}

// Geaendert wird das Passwort erst nach einer Bestaetigung per Mail: wer an einem offenen Geraet
// sitzt, soll es nicht im Vorbeigehen austauschen koennen. Den Link zu oeffnen beweist, dass das
// Postfach dem Konto gehoert -- danach fragt die App von selbst nach dem neuen Passwort.
private struct PasswordChangeView: View {
    let controller: AccountController

    @State private var didSend = false

    private var email: String? {
        controller.accountEmail ?? controller.account?.email
    }

    var body: some View {
        Form {
            Section {
                Text("Wir schicken dir eine Mail an \(email ?? String(localized: "deine Adresse")). Sobald du den Link darin öffnest, fragt dich die App nach einem neuen Passwort.")
            }

            Section {
                Button(didSend ? "Mail erneut senden" : "Bestätigungsmail senden") {
                    guard let email else { return }
                    Task {
                        await controller.sendPasswordReset(email: email)
                        didSend = controller.errorMessage == nil
                    }
                }
                .disabled(controller.isWorking || email == nil)
            }

            if didSend {
                Section {
                    Label("Mail verschickt", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage = controller.errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(AppTheme.standard.destructiveColor)
                }
            }
        }
        .navigationTitle("Passwort ändern")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NewPasswordSheet: View {
    let controller: AccountController

    @State private var password = ""
    @State private var repeated = ""
    @FocusState private var isFocused: Bool

    private var isValid: Bool {
        password.count >= 6 && password == repeated
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Neues Passwort", text: $password)
                        .textContentType(.newPassword)
                        .focused($isFocused)

                    SecureField("Wiederholen", text: $repeated)
                        .textContentType(.newPassword)
                } footer: {
                    Text("Mindestens 6 Zeichen.")
                }

                if let errorMessage = controller.errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AppTheme.standard.destructiveColor)
                    }
                }
            }
            .navigationTitle("Neues Passwort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Später") { controller.requiresNewPassword = false }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        Task { await controller.updatePassword(password) }
                    }
                    .disabled(!isValid || controller.isWorking)
                }
            }
            .onAppear { isFocused = true }
        }
    }
}

// Aus dem Gastkonto ein echtes. Kein neues Konto und kein Umziehen der Daten: der Server
// bekommt Adresse und Passwort an **dieselbe** Zeile in `auth.users`, die Nutzerkennung bleibt.
// Deshalb behalten Mitgliedschaften, angelegte Artikel und das Profilbild ihren Besitzer.
private struct GuestUpgradeView: View {
    @Environment(\.dismiss) private var dismiss

    let controller: AccountController

    @State private var email = ""
    @State private var password = ""
    @State private var repeatedPassword = ""
    @State private var isWorking = false

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        EmailAddress.isValid(trimmedEmail)
            && password.count >= SignUpForm.minimumPasswordLength
            && password == repeatedPassword
            && !isWorking
    }

    var body: some View {
        Form {
            Section {
                TextField("E-Mail", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Passwort", text: $password)
                    .textContentType(.newPassword)

                // Erst wenn das Passwort lang genug ist -- dieselbe Regel wie beim Registrieren:
                // wer noch tippt, soll nicht schon nach einer Wiederholung gefragt werden.
                if password.count >= SignUpForm.minimumPasswordLength {
                    SecureField("Passwort wiederholen", text: $repeatedPassword)
                        .textContentType(.newPassword)
                }
            } footer: {
                if SignUpForm.showsMismatch(password: password, repeatPassword: repeatedPassword) {
                    Text("Die Passwörter stimmen nicht überein.")
                        .foregroundStyle(AppTheme.standard.destructiveColor)
                }
            }

            Section {
                Button(action: save) {
                    HStack {
                        if isWorking { ProgressView() }
                        Text("Konto sichern")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(!canSave)
            } footer: {
                Text("Danach kannst du dich auf jedem Gerät mit dieser Adresse anmelden. Deine Listen und alles, was du beigetragen hast, bleiben erhalten.")
            }

            if let errorMessage = controller.errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.standard.destructiveColor)
                }
            }
        }
        .navigationTitle("Konto sichern")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    private func save() {
        guard canSave else { return }
        Task {
            isWorking = true
            defer { isWorking = false }
            if await controller.upgradeToAccount(email: trimmedEmail, password: password) {
                dismiss()
            }
        }
    }
}
