import Foundation
import SwiftData

struct FinanceExportTransaction: Sendable {
    let title: String
    let amount: Double
    let date: Date
    let category: String
    let isRecurring: Bool
}

nonisolated enum FinanceExportFormat: String, CaseIterable, Identifiable, Sendable {
    case pdf = "PDF"
    case csv = "CSV"
    case json = "JSON"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .pdf: "pdf"
        case .csv: "csv"
        case .json: "json"
        }
    }

    var menuTitle: String {
        switch self {
        case .pdf: String(localized: "Als PDF exportieren")
        case .csv: String(localized: "Als CSV exportieren")
        case .json: String(localized: "Als JSON exportieren")
        }
    }

    var systemImageName: String {
        switch self {
        case .pdf: "doc.richtext"
        case .csv: "tablecells"
        case .json: "curlybraces"
        }
    }
}

nonisolated enum FinanceExportBuilder {
    static func fileName(format: FinanceExportFormat, interval: DateInterval) -> String {
        let start = fileDateFormatter.string(from: interval.start)
        let end = fileDateFormatter.string(from: lastIncludedDay(of: interval))
        let range = start == end ? start : "\(start)_\(end)"
        return "YuTrack-Finanzen-\(range).\(format.fileExtension)"
    }

    static func csv(_ transactions: [FinanceExportTransaction]) -> String {
        let header = ["Datum", "Beschreibung", "Kategorie", "Betrag"]
        let rows = transactions.map { transaction in
            [
                displayDateFormatter.string(from: transaction.date),
                transaction.title,
                transaction.category,
                decimalString(transaction.amount)
            ]
        }

        return ([header] + rows)
            .map { $0.map(escapedCSVField).joined(separator: ";") }
            .joined(separator: "\r\n")
    }

    static func json(
        _ transactions: [FinanceExportTransaction],
        interval: DateInterval,
        filters: [String]
    ) throws -> String {
        let income = transactions.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
        let expenses = transactions.filter { $0.amount < 0 }.reduce(0) { $0 + abs($1.amount) }

        let payload = FinanceExportPayload(
            exportiertAm: isoFormatter.string(from: Date()),
            zeitraum: FinanceExportPayload.Zeitraum(
                von: isoDayFormatter.string(from: interval.start),
                bis: isoDayFormatter.string(from: lastIncludedDay(of: interval))
            ),
            filter: filters,
            summe: FinanceExportPayload.Summe(
                einnahmen: rounded(income),
                ausgaben: rounded(expenses),
                saldo: rounded(income - expenses)
            ),
            buchungen: transactions.map { transaction in
                FinanceExportPayload.Buchung(
                    datum: isoDayFormatter.string(from: transaction.date),
                    beschreibung: transaction.title,
                    kategorie: transaction.category,
                    betrag: rounded(transaction.amount)
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    static func temporaryFileURL(fileName: String, contents: String) throws -> URL {
        try temporaryFileURL(fileName: fileName, data: Data(contents.utf8))
    }

    static func temporaryFileURL(fileName: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func lastIncludedDay(of interval: DateInterval) -> Date {
        let calendar = Calendar.current
        let previousDay = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        return max(previousDay, interval.start)
    }

    private static func escapedCSVField(_ value: String) -> String {
        guard value.contains(";") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func decimalString(_ value: Double) -> String {
        String(format: "%.2f", rounded(value)).replacingOccurrences(of: ".", with: ",")
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    private static let isoDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let isoFormatter = ISO8601DateFormatter()
}

nonisolated private struct FinanceExportPayload: Encodable {
    struct Zeitraum: Encodable {
        let von: String
        let bis: String
    }

    struct Summe: Encodable {
        let einnahmen: Double
        let ausgaben: Double
        let saldo: Double
    }

    struct Buchung: Encodable {
        let datum: String
        let beschreibung: String
        let kategorie: String
        let betrag: Double
    }

    let exportiertAm: String
    let zeitraum: Zeitraum
    let filter: [String]
    let summe: Summe
    let buchungen: [Buchung]
}

enum FinanceExportLoader {
    static func transactions(for filter: FinanceTransactionFilter) -> [FinanceExportTransaction] {
        let context = ModelContext(YuTrackModelContainer.shared)
        let fetched = ((try? context.fetch(filter.descriptor())) ?? []).filter(filter.includes)
        return fetched.map { transaction in
            FinanceExportTransaction(
                title: transaction.title,
                amount: transaction.amount,
                date: transaction.date,
                category: transaction.category,
                isRecurring: transaction.recurrenceID != nil
            )
        }
    }
}

nonisolated struct FinanceExportRequest: Sendable {
    let format: FinanceExportFormat
    let fileName: String
    let filter: FinanceTransactionFilter
    let interval: DateInterval
    let filters: [String]
    let palette: FinancePDFPalette
}

@MainActor
enum FinanceExportPreparer {
    static func prepare(_ request: FinanceExportRequest) async throws -> URL {
        let rows = FinanceExportLoader.transactions(for: request.filter)

        switch request.format {
        case .pdf:
            let report = FinancePDFReport(
                interval: request.interval,
                filters: request.filters,
                transactions: rows,
                palette: request.palette
            )

            guard let data = await FinancePDFRenderer.data(for: report) else {
                throw FinanceExportError.renderingFailed
            }
            return try FinanceExportBuilder.temporaryFileURL(fileName: request.fileName, data: data)

        case .csv:
            let text = await Task.detached { FinanceExportBuilder.csv(rows) }.value
            return try FinanceExportBuilder.temporaryFileURL(fileName: request.fileName, contents: text)

        case .json:
            let interval = request.interval
            let filters = request.filters
            let text = try await Task.detached {
                try FinanceExportBuilder.json(rows, interval: interval, filters: filters)
            }.value
            return try FinanceExportBuilder.temporaryFileURL(fileName: request.fileName, contents: text)
        }
    }
}

nonisolated enum FinanceExportError: LocalizedError {
    case renderingFailed

    var errorDescription: String? {
        switch self {
        case .renderingFailed:
            String(localized: "Das PDF konnte nicht erzeugt werden.")
        }
    }
}
