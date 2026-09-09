import PDFKit
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FinanceReceiptsOverviewView: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.modelContext) private var modelContext

    @Query private var attachments: [TransactionAttachment]
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]

    @State private var searchText = ""
    @State private var openedReceipts: FinanceReceiptViewerRequest?
    @State private var editedTransaction: Transaction?

    private var entries: [FinanceReceiptEntry] {
        attachments
            .map(FinanceReceiptEntry.init)
            .filter { $0.matches(searchText) }
            .sorted { lhs, rhs in
                if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
                return lhs.id.uuidString > rhs.id.uuidString
            }
    }

    var body: some View {
        let visibleEntries = entries
        let sections = FinanceReceiptSection.sections(for: visibleEntries)

        return List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        FinanceReceiptRow(
                            entry: entry,
                            emoji: emoji(for: entry),
                            dateDisplayFormat: dateDisplayFormat,
                            onOpenReceipt: { open(entry) },
                            onOpenTransaction: { editedTransaction = entry.transaction }
                        )
                    }
                } header: {
                    HStack {
                        Text(section.title(dateDisplayFormat: dateDisplayFormat))
                        Spacer()
                        Text("\(section.entries.count)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if visibleEntries.isEmpty {
                emptyState
            }
        }
        .searchable(text: $searchText, prompt: Text("Beleg oder Buchung suchen"))
        .navigationTitle("Belege")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $openedReceipts) { request in
            ReceiptViewer(
                documents: request.documents,
                initialSelection: request.initialSelection,
                onOpenTransaction: request.transaction.map { transaction in
                    { editedTransaction = transaction }
                }
            )
        }
        .sheet(item: $editedTransaction, onDismiss: persistChanges) { transaction in
            AddTransactionView(transaction: transaction)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if searchText.isEmpty {
            ContentUnavailableView(
                "Keine Belege",
                systemImage: "doc.text.image",
                description: Text("Belege, die du an eine Buchung hängst, sammeln sich hier.")
            )
        } else {
            ContentUnavailableView.search(text: searchText)
        }
    }

    private func emoji(for entry: FinanceReceiptEntry) -> String {
        guard let category = entry.transaction?.category else { return "📄" }
        return categories.first(where: { $0.name == category })?.emoji ?? "💰"
    }

    // Gezeigt werden die Belege der ganzen Buchung, damit sich zwischen ihnen blaettern laesst.
    // Ein Beleg, dessen Datei noch aussteht, oeffnet trotzdem: der leere Zustand des Viewers sagt
    // mehr als ein Tipp, der nichts tut.
    private func open(_ entry: FinanceReceiptEntry) {
        let documents = (entry.transaction?.attachments ?? [entry.attachment])
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap(ReceiptDocument.init)

        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        openedReceipts = FinanceReceiptViewerRequest(
            documents: documents,
            initialSelection: entry.id,
            transaction: entry.transaction
        )
    }

    private func persistChanges() {
        try? modelContext.save()
    }
}

struct FinanceReceiptEntry: Identifiable {
    let attachment: TransactionAttachment

    init(_ attachment: TransactionAttachment) {
        self.attachment = attachment
    }

    var id: UUID { attachment.id }

    var transaction: Transaction? { attachment.transaction }

    var sortDate: Date { transaction?.date ?? attachment.createdAt }

    var title: String {
        if let title = transaction?.title, !title.isEmpty { return title }
        if !attachment.fileName.isEmpty { return attachment.fileName }
        return String(localized: "Beleg")
    }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let haystack = [
            transaction?.title,
            transaction?.category,
            transaction?.notes,
            attachment.fileName
        ]
        .compactMap { $0 }
        .joined(separator: " ")

        return haystack.localizedCaseInsensitiveContains(trimmed)
    }
}

// Belege ohne Buchung sind kein Fehlerfall, sondern ein Zwischenstand: der Abgleich kann eine
// Beleg-Zeile vor ihrer Buchung liefern. Sie bekommen deshalb einen eigenen Abschnitt, statt
// unter einem falschen Monat zu stehen.
//
// Die Gruppierung arbeitet auf Datumsangaben und Positionen statt auf den Modellen, damit sie
// sich ohne SwiftData isoliert pruefen laesst.
nonisolated enum FinanceReceiptGrouping {
    struct IndexGroup: Equatable {
        let month: Date?
        let indices: [Int]
    }

    static func groups(months dates: [Date?], calendar: Calendar = .current) -> [IndexGroup] {
        var months: [Date] = []
        var byMonth: [Date: [Int]] = [:]
        var orphans: [Int] = []

        for (index, date) in dates.enumerated() {
            guard let date,
                  let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) else {
                orphans.append(index)
                continue
            }

            if byMonth[month] == nil {
                months.append(month)
                byMonth[month] = []
            }
            byMonth[month]?.append(index)
        }

        var groups = months.map { IndexGroup(month: $0, indices: byMonth[$0] ?? []) }
        if !orphans.isEmpty {
            groups.append(IndexGroup(month: nil, indices: orphans))
        }
        return groups
    }
}

struct FinanceReceiptSection: Identifiable {
    let id: String
    let month: Date?
    let entries: [FinanceReceiptEntry]

    static func sections(for entries: [FinanceReceiptEntry], calendar: Calendar = .current) -> [FinanceReceiptSection] {
        FinanceReceiptGrouping
            .groups(months: entries.map { $0.transaction == nil ? nil : $0.sortDate }, calendar: calendar)
            .map { group in
                FinanceReceiptSection(
                    id: group.month.map { String($0.timeIntervalSinceReferenceDate) } ?? "orphans",
                    month: group.month,
                    entries: group.indices.map { entries[$0] }
                )
            }
    }

    func title(dateDisplayFormat: DateDisplayFormat) -> String {
        guard let month else { return String(localized: "Ohne Buchung") }
        return month.formatted(DateDisplay.styled(.dateTime.month(.wide).year(), format: dateDisplayFormat))
    }
}

// Links der Beleg, rechts die Buchung -- beides eigene Tap-Ziele: der Beleg oeffnet den
// Betrachter, die Angaben daneben die Buchung.
private struct FinanceReceiptRow: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let entry: FinanceReceiptEntry
    let emoji: String
    let dateDisplayFormat: DateDisplayFormat
    let onOpenReceipt: () -> Void
    let onOpenTransaction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpenReceipt) {
                FinanceReceiptPreview(attachment: entry.attachment)
                    .frame(width: 44, height: 58)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Beleg ansehen"))

            details
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button {
                onOpenReceipt()
            } label: {
                Label("Beleg ansehen", systemImage: "doc.text.magnifyingglass")
            }

            if entry.transaction != nil {
                Button {
                    onOpenTransaction()
                } label: {
                    Label("Buchung bearbeiten", systemImage: "pencil")
                }
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        if let transaction = entry.transaction {
            Button(action: onOpenTransaction) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(transaction.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Text(emoji)
                            Text(transaction.category)
                                .lineLimit(1)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(transaction.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Text(transaction.amount, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(transaction.amount < 0 ? Color.primary : theme.incomeColor)
                        .lineLimit(1)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Öffnet die Buchung"))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text("Ohne Buchung")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// Der Beleg wird verkleinert im Hintergrund gerendert und im Zwischenspeicher gehalten: die
// Originale sind mehrere Megabyte gross, und beim Zurueckscrollen kaeme sonst jede Zeile erneut
// durch das Rendern.
//
// `attachment.data` liegt in `.externalStorage` und wird beim Zugriff von der Platte geholt --
// deshalb steht die Pruefung im Ladeschritt und nicht im `body`, der je Zeile vielfach laeuft.
private struct FinanceReceiptPreview: View {
    let attachment: TransactionAttachment

    @State private var image: UIImage?
    @State private var isRendering = false
    @State private var isFileMissing = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(uiColor: .tertiarySystemFill))

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if isFileMissing, attachment.remoteStoragePath != nil {
                placeholder(systemImage: "icloud.and.arrow.down")
            } else if isRendering {
                ProgressView()
                    .controlSize(.small)
            } else {
                placeholder(systemImage: attachment.isPDF ? "doc.text" : "doc.richtext")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .task(id: attachment.id) {
            await loadPreview()
        }
    }

    private func placeholder(systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func loadPreview() async {
        if let cached = ReceiptThumbnailCache.shared.image(for: attachment.id) {
            image = cached
            return
        }
        guard image == nil else { return }
        guard let data = attachment.data else {
            isFileMissing = true
            return
        }
        isFileMissing = false

        isRendering = true
        defer { isRendering = false }

        let isPDF = attachment.isPDF
        let rendered = await Task.detached(priority: .utility) {
            isPDF
                ? ReceiptThumbnailRenderer.firstPagePNG(ofPDF: data, size: CGSize(width: 180, height: 240))
                : ReceiptThumbnailRenderer.downscaledImage(data, longestEdge: 240)
        }.value

        guard let rendered, let decoded = UIImage(data: rendered) else { return }
        ReceiptThumbnailCache.shared.store(decoded, for: attachment.id)
        image = decoded
    }
}

final class ReceiptThumbnailCache {
    static let shared = ReceiptThumbnailCache()

    private let cache = NSCache<NSUUID, UIImage>()

    private init() {
        cache.countLimit = 300
    }

    func image(for id: UUID) -> UIImage? {
        cache.object(forKey: id as NSUUID)
    }

    func store(_ image: UIImage, for id: UUID) {
        cache.setObject(image, forKey: id as NSUUID)
    }
}

struct FinanceReceiptViewerRequest: Identifiable {
    let id = UUID()
    let documents: [ReceiptDocument]
    let initialSelection: UUID?
    let transaction: Transaction?
}
