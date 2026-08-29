import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ReceiptFileRequest: Identifiable, Sendable {
    let id = UUID()
    let data: Data
    let fileName: String
    let typeIdentifier: String
}

private struct ReceiptDraftBox: Identifiable {
    let id = UUID()
    let draft: ReceiptDraft
}

struct ReceiptCaptureModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var incomingFile: ReceiptFileRequest?
    // Ohne Vorbelegung fehlt der Buchung Beschreibung und Kategorie; dann bleibt es beim Beleg.
    var bookingPrefill: TransactionPrefill?

    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query private var merchantRules: [ReceiptMerchantRule]

    @State private var showingScanner = false
    @State private var showingPhotoPicker = false
    @State private var showingFileImporter = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var draftBox: ReceiptDraftBox?
    @State private var openedPrefill: TransactionPrefill?
    @State private var isReading = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(dialogTitle, isPresented: $isPresented, titleVisibility: .visible) {
                ForEach(ReceiptSourceOption.allCases) { option in
                    if option.isAvailable {
                        Button(option.displayName) { select(option) }
                    }
                }
                if let bookingPrefill {
                    Button("Buchung ohne Beleg") { openedPrefill = bookingPrefill }
                }
                Button("Nicht jetzt", role: .cancel) { }
            } message: {
                Text(dialogMessage)
            }
            .sheet(isPresented: $showingScanner) {
                ReceiptDocumentScanner(
                    onScan: { data in
                        showingScanner = false
                        read(data: data, typeIdentifier: UTType.jpeg.identifier, fileName: "Bon.jpg")
                    },
                    onCancel: { showingScanner = false }
                )
                .ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.pdf, .image],
                allowsMultipleSelection: false,
                onCompletion: handleFileSelection
            )
            .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhoto, matching: .images)
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                selectedPhoto = nil
                Task { await readPickedPhoto(item) }
            }
            .onChange(of: incomingFile?.id) { _, _ in
                guard let incomingFile else { return }
                self.incomingFile = nil
                read(
                    data: incomingFile.data,
                    typeIdentifier: incomingFile.typeIdentifier,
                    fileName: incomingFile.fileName
                )
            }
            .sheet(item: $draftBox) { box in
                AddTransactionView(receipt: box.draft)
            }
            .sheet(item: $openedPrefill) { prefill in
                AddTransactionView(prefill: prefill)
            }
            .overlay {
                if isReading {
                    ReceiptReadingOverlay()
                }
            }
    }

    private var dialogTitle: LocalizedStringKey {
        bookingPrefill == nil ? "Bon hinzufügen?" : "Einkauf buchen?"
    }

    private var dialogMessage: LocalizedStringKey {
        bookingPrefill == nil
            ? "Aus dem Beleg werden Betrag, Geschäft und Kategorie gelesen."
            : "Aus einem Beleg werden Betrag und Kategorie gelesen. Ohne Beleg gibst du nur den Betrag ein."
    }

    private func select(_ option: ReceiptSourceOption) {
        switch option {
        case .scanner: showingScanner = true
        case .photos: showingPhotoPicker = true
        case .files: showingFileImporter = true
        }
    }

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        guard let data = try? Data(contentsOf: url) else { return }
        read(
            data: data,
            typeIdentifier: UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.data.identifier,
            fileName: url.lastPathComponent
        )
    }

    private func readPickedPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        read(data: data, typeIdentifier: UTType.jpeg.identifier, fileName: "Bon.jpg")
    }

    private func read(data: Data, typeIdentifier: String, fileName: String) {
        guard !isReading else { return }
        isReading = true

        let categoryNames = categories.map(\.name)
        let knownMerchants = ReceiptMerchantBuilder.build(rules: merchantRules)

        Task {
            let draft = await ReceiptImportService.makeDraft(
                data: data,
                typeIdentifier: typeIdentifier,
                fileName: fileName,
                categoryNames: categoryNames,
                knownMerchants: knownMerchants
            )
            isReading = false
            draftBox = ReceiptDraftBox(draft: draft)
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        }
    }
}

private struct ReceiptReadingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                ProgressView()
                Text("Beleg wird gelesen …")
                    .font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .transition(.opacity)
    }
}

extension View {
    func receiptCapture(
        isPresented: Binding<Bool>,
        incomingFile: Binding<ReceiptFileRequest?> = .constant(nil),
        bookingPrefill: TransactionPrefill? = nil
    ) -> some View {
        modifier(
            ReceiptCaptureModifier(
                isPresented: isPresented,
                incomingFile: incomingFile,
                bookingPrefill: bookingPrefill
            )
        )
    }
}
