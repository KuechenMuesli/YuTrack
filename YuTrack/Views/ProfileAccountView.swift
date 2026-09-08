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

            if controller.canChangePassword {
                Section {
                    NavigationLink("Passwort ändern") {
                        PasswordChangeView(controller: controller)
                    }
                }
            }

            Section {
                Button("Abmelden", role: .destructive) {
                    signOutAfterUploading()
                }
            }

            Section {
                Button("Account löschen", role: .destructive) {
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
        .photosPicker(isPresented: $isChoosingFromLibrary, selection: $selectedPhoto, matching: .images)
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
            selectedPhoto = nil
            isPreparingPhoto = true
            Task {
                defer { isPreparingPhoto = false }
                guard let data = try? await photo.loadTransferable(type: Data.self) else { return }
                prepareCrop(from: data)
            }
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
        .confirmationDialog("Account wirklich löschen?", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
            Button("Account löschen", role: .destructive) {
                Task {
                    guard await controller.deleteAccount() else { return }
                    AccountScope.clearAfterAccountDeletion(in: modelContext)
                    controller.signOut()
                }
            }
            Button("Abbrechen", role: .cancel) { }
        } message: {
            Text("Listen, Buchungen, Belege und Mahlzeiten werden endgültig gelöscht. Das lässt sich nicht rückgängig machen.")
        }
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
                controller.signOut()
                return
            }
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

// Das alte Passwort einmal eingeben: es ist der Beleg, dass hier der Kontoinhaber sitzt und
// nicht jemand an einem offen liegenden Geraet. Geprueft wird es serverseitig, indem sich die App
// damit noch einmal anmeldet -- eine eigene Pruefung gaebe es sonst nirgends.
private struct PasswordChangeView: View {
    @Environment(\.dismiss) private var dismiss

    let controller: AccountController

    @State private var current = ""
    @State private var password = ""
    @State private var repeated = ""
    @FocusState private var focus: Field?

    private enum Field {
        case current
        case password
        case repeated
    }

    private var isValid: Bool {
        !current.isEmpty && password.count >= 6 && password == repeated
    }

    var body: some View {
        Form {
            Section {
                SecureField("Aktuelles Passwort", text: $current)
                    .textContentType(.password)
                    .focused($focus, equals: .current)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
            }

            Section {
                SecureField("Neues Passwort", text: $password)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .password)
                    .submitLabel(.next)
                    .onSubmit { focus = .repeated }

                SecureField("Wiederholen", text: $repeated)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .repeated)
                    .submitLabel(.done)
            } footer: {
                Text("Mindestens 6 Zeichen.")
            }

            if let errorMessage = controller.errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Passwort ändern")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Sichern") {
                    Task {
                        guard await controller.changePassword(current: current, new: password) else { return }
                        dismiss()
                    }
                }
                .disabled(!isValid || controller.isWorking)
            }
        }
        .onAppear { focus = .current }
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
                            .foregroundStyle(.red)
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
                    Button("Sichern") {
                        Task { await controller.updatePassword(password) }
                    }
                    .disabled(!isValid || controller.isWorking)
                }
            }
            .onAppear { isFocused = true }
        }
    }
}
