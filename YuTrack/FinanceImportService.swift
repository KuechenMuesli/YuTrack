import Foundation
import NaturalLanguage
import zlib

#if canImport(FoundationModels)
import FoundationModels
#endif

struct ImportedFinanceTransaction: Hashable, Sendable {
    let title: String
    let amount: Double
    let date: Date
    let sourceCategory: String?
}

struct FinanceImportResult: Sendable {
    let transactions: [ImportedFinanceTransaction]
}

enum FinanceImportSource: String, CaseIterable, Identifiable, Sendable {
    case yuTrack = "YuTrack"
    case monee = "Monee"
    case ynab = "YNAB"
    case genericCSV = "CSV Allgemein"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .yuTrack: "YuTrack"
        case .monee: "Monee"
        case .ynab: "YNAB"
        case .genericCSV: String(localized: "CSV Allgemein")
        }
    }

    var supportedFileDescription: String {
        switch self {
        case .yuTrack:
            String(localized: "Eigener Export aus der Finanzen-Ansicht als CSV oder JSON.")
        case .monee:
            String(localized: "Monee Excel-Export (.xlsx) oder CSV mit Datum, Betrag, Beschreibung und Kategorie.")
        case .ynab:
            String(localized: "YNAB CSV mit Date, Payee, Memo und entweder Amount oder Outflow/Inflow.")
        case .genericCSV:
            String(localized: "CSV mit erkennbaren Spalten fuer Datum, Beschreibung, Betrag und optional Kategorie.")
        }
    }
}

enum FinanceImportError: LocalizedError {
    case invalidWorkbook
    case invalidJSONStructure
    case unsupportedCompression
    case missingWorksheet
    case missingRequiredColumns
    case unsupportedFileType
    case noImportableRows

    var errorDescription: String? {
        switch self {
        case .invalidWorkbook:
            String(localized: "Die Datei konnte nicht als Excel-Arbeitsmappe gelesen werden.")
        case .invalidJSONStructure:
            String(localized: "Die JSON-Datei enthaelt keine erkennbare Liste von Buchungen.")
        case .unsupportedCompression:
            String(localized: "Die Excel-Datei nutzt ein nicht unterstuetztes Kompressionsformat.")
        case .missingWorksheet:
            String(localized: "In der Datei wurde kein Tabellenblatt mit Finanzdaten gefunden.")
        case .missingRequiredColumns:
            String(localized: "Die Datei enthaelt nicht die erwarteten Spalten fuer den gewaehlten Anbieter.")
        case .unsupportedFileType:
            String(localized: "Dieser Dateityp wird fuer den gewaehlten Anbieter nicht unterstuetzt.")
        case .noImportableRows:
            String(localized: "In der Datei wurden keine importierbaren Buchungen gefunden.")
        }
    }
}

struct FinanceImportService: Sendable {
    init() {}

    func importTransactions(from url: URL, source: FinanceImportSource) throws -> FinanceImportResult {
        let fileExtension = url.pathExtension.lowercased()
        let transactions: [ImportedFinanceTransaction]

        switch (source, fileExtension) {
        case (.yuTrack, "csv"):
            transactions = try FinanceCSVParser(profile: .generic).parse(url: url)
        case (.yuTrack, "json"):
            transactions = try FinanceJSONParser().parse(url: url)
        case (.monee, "xlsx"):
            transactions = try MoneeWorkbookParser().parse(url: url)
        case (.monee, "csv"):
            transactions = try FinanceCSVParser(profile: .monee).parse(url: url)
        case (.ynab, "csv"):
            transactions = try FinanceCSVParser(profile: .ynab).parse(url: url)
        case (.genericCSV, "csv"):
            transactions = try FinanceCSVParser(profile: .generic).parse(url: url)
        default:
            throw FinanceImportError.unsupportedFileType
        }

        guard !transactions.isEmpty else {
            throw FinanceImportError.noImportableRows
        }

        return FinanceImportResult(transactions: transactions)
    }
}

struct FinanceCategoryResolution: Sendable {
    let categoryName: String
}

enum FinanceCategoryResolver {
    static func resolve(
        sourceCategory: String?,
        title: String,
        categoryNames: [String],
        existingTransactions: [Transaction]
    ) async -> FinanceCategoryResolution {
        let fallbackName = categoryNames.first { $0 == "Sonstiges" }
            ?? categoryNames.first
            ?? "Sonstiges"
        let sourceCategory = sourceCategory?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookupText = [sourceCategory, title]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !lookupText.isEmpty, !categoryNames.isEmpty else {
            return FinanceCategoryResolution(categoryName: fallbackName)
        }

        if let sourceCategory,
           let exactCategory = categoryNames.first(where: { normalized($0) == normalized(sourceCategory) }) {
            return FinanceCategoryResolution(categoryName: exactCategory)
        }

        if let modelCategory = await FoundationFinanceCategoryClassifier.classify(
            text: lookupText,
            categoryNames: categoryNames,
            fallbackName: fallbackName
        ) {
            return FinanceCategoryResolution(categoryName: modelCategory)
        }

        return resolveSynchronously(
            text: lookupText,
            categoryNames: categoryNames,
            existingTransactions: existingTransactions,
            fallbackName: fallbackName
        )
    }

    static func resolveSynchronously(
        text: String,
        categoryNames: [String],
        existingTransactions: [Transaction],
        fallbackName: String
    ) -> FinanceCategoryResolution {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .german)
            ?? NLEmbedding.sentenceEmbedding(for: .english) else {
            return FinanceCategoryResolution(categoryName: fallbackName)
        }

        let normalizedText = normalized(text)
        guard !normalizedText.isEmpty else {
            return FinanceCategoryResolution(categoryName: fallbackName)
        }

        let scoredCategories = categoryNames.compactMap { categoryName -> (name: String, distance: Double, hasEvidence: Bool)? in
            let transactionTitles = existingTransactions
                .filter { $0.category == categoryName }
                .map(\.title)
            let phrases = [categoryName] + transactionTitles
            let distances = phrases.compactMap { phrase -> Double? in
                let normalizedPhrase = normalized(phrase)
                guard !normalizedPhrase.isEmpty else { return nil }
                let distance = embedding.distance(between: normalizedText, and: normalizedPhrase, distanceType: .cosine)
                guard distance.isFinite, distance < 1.5 else { return nil }
                return distance
            }

            guard let bestDistance = distances.min() else { return nil }
            return (categoryName, bestDistance, !transactionTitles.isEmpty)
        }
        .sorted { $0.distance < $1.distance }

        guard let best = scoredCategories.first,
              best.name != fallbackName else {
            return FinanceCategoryResolution(categoryName: fallbackName)
        }

        let secondDistance = scoredCategories.dropFirst().first?.distance ?? 2.0
        let requiredDistance = best.hasEvidence ? 0.58 : 0.36
        guard best.distance <= requiredDistance,
              secondDistance - best.distance >= 0.06 else {
            return FinanceCategoryResolution(categoryName: fallbackName)
        }

        return FinanceCategoryResolution(categoryName: best.name)
    }

    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

enum FoundationFinanceCategoryClassifier {
    static func classify(text: String, categoryNames: [String], fallbackName: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 18.0, *) {
            return await classifyWithFoundationModels(
                text: text,
                categoryNames: categoryNames,
                fallbackName: fallbackName
            )
        }
        #endif

        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 18.0, *)
    private static func classifyWithFoundationModels(text: String, categoryNames: [String], fallbackName: String) async -> String? {
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }

        let allowedCategories = categoryNames.joined(separator: "\n- ")
        let instructions = """
        Du klassifizierst Finanzbuchungen in genau eine vorhandene Kategorie.
        Antworte ausschliesslich mit einem exakten Kategorienamen aus der Liste.
        Wenn keine Kategorie eindeutig passt, antworte mit \(fallbackName).
        """
        let prompt = """
        Buchung: \(text)

        Vorhandene Kategorien:
        - \(allowedCategories)
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            let categoryName = response.content.trimmingCharacters(in: .whitespacesAndNewlines)

            if categoryNames.contains(categoryName) {
                return categoryName
            }

            return categoryNames.first { categoryName.localizedCaseInsensitiveContains($0) }
                ?? categoryNames.first { $0.localizedCaseInsensitiveContains(categoryName) }
        } catch {
            return nil
        }
    }
    #endif
}

private struct MoneeWorkbookParser {
    init() {}

    func parse(url: URL) throws -> [ImportedFinanceTransaction] {
        let data = try Data(contentsOf: url)
        let archive = try FinanceXLSXArchive(data: data)
        let sharedStrings = try sharedStrings(from: archive.entry(named: "xl/sharedStrings.xml"))
        guard let worksheetData = try archive.entry(named: "xl/worksheets/sheet1.xml") else {
            throw FinanceImportError.missingWorksheet
        }

        let rows = SpreadsheetXMLParser(data: worksheetData, sharedStrings: sharedStrings).parse()
        return try FinanceRowParser(profile: .monee).parse(rows: rows)
    }

    private func sharedStrings(from data: Data?) throws -> [String] {
        guard let data else { return [] }
        return SharedStringsXMLParser(data: data).parse()
    }
}

private struct FinanceCSVParser {
    let profile: FinanceRowProfile

    func parse(url: URL) throws -> [ImportedFinanceTransaction] {
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let records = CSVRecordParser(text: text).parse()
        guard let header = records.first else {
            throw FinanceImportError.missingRequiredColumns
        }

        let rows = records.dropFirst().map { values in
            Dictionary(uniqueKeysWithValues: zip(header.indices.map { Self.columnName(for: $0) }, values))
        }
        let headerRow = Dictionary(uniqueKeysWithValues: header.enumerated().map { index, value in
            (Self.columnName(for: index), value)
        })

        return try FinanceRowParser(profile: profile).parse(rows: [headerRow] + rows)
    }

    private static func columnName(for index: Int) -> String {
        var number = index + 1
        var result = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            result.insert(Character(UnicodeScalar(65 + remainder)!), at: result.startIndex)
            number = (number - 1) / 26
        }
        return result
    }
}

private enum FinanceRowProfile {
    case monee
    case ynab
    case generic
}

private struct FinanceRowParser {
    let profile: FinanceRowProfile

    func parse(rows: [[String: String]]) throws -> [ImportedFinanceTransaction] {
        guard let headerRow = rows.first else {
            throw FinanceImportError.missingRequiredColumns
        }

        let columns = FinanceImportColumns(headerRow: headerRow, profile: profile)
        guard columns.isComplete else {
            throw FinanceImportError.missingRequiredColumns
        }

        let calendar = Calendar.current
        return rows.dropFirst().compactMap { row in
            guard let rawDate = row[columns.date],
                  let date = Self.date(from: rawDate, calendar: calendar),
                  let amount = Self.amount(from: row, columns: columns) else {
                return nil
            }

            let title = Self.title(from: row, columns: columns)
            guard !title.isEmpty else { return nil }

            return ImportedFinanceTransaction(
                title: title,
                amount: amount,
                date: calendar.startOfDay(for: date),
                sourceCategory: columns.category.flatMap { row[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    private static func title(from row: [String: String], columns: FinanceImportColumns) -> String {
        let primary = columns.title.flatMap { row[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = columns.memo.flatMap { row[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = columns.category.flatMap { row[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let primary, !primary.isEmpty, let secondary, !secondary.isEmpty, primary != secondary {
            return "\(primary) - \(secondary)"
        }

        if let primary, !primary.isEmpty {
            return primary
        }

        if let secondary, !secondary.isEmpty {
            return secondary
        }

        return category ?? ""
    }

    private static func amount(from row: [String: String], columns: FinanceImportColumns) -> Double? {
        if let amountColumn = columns.amount,
           let amount = number(from: row[amountColumn]) {
            return amount
        }

        let outflow = columns.outflow.flatMap { number(from: row[$0]) } ?? 0
        let inflow = columns.inflow.flatMap { number(from: row[$0]) } ?? 0
        if outflow != 0 || inflow != 0 {
            return inflow - abs(outflow)
        }

        return nil
    }

    private static func date(from value: String, calendar: Calendar) -> Date? {
        FinanceValueParser.date(from: value, calendar: calendar)
    }

    private static func number(from value: String?) -> Double? {
        FinanceValueParser.number(from: value)
    }
}

nonisolated enum FinanceValueParser {
    static func date(from value: String, calendar: Calendar) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let serialNumber = Double(trimmed) {
            var components = DateComponents()
            components.calendar = Calendar(identifier: .gregorian)
            components.year = 1899
            components.month = 12
            components.day = 30
            guard let baseDate = components.date else { return nil }
            return calendar.date(byAdding: .day, value: Int(serialNumber.rounded(.down)), to: baseDate)
        }

        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let formats: [(String, String)] = [
            ("de_DE", "d. MMMM yyyy"),
            ("de_DE", "dd.MM.yyyy"),
            ("de_DE", "dd.MM.yy"),
            ("en_US_POSIX", "yyyy-MM-dd"),
            ("en_US_POSIX", "MM/dd/yyyy"),
            ("en_US_POSIX", "M/d/yyyy"),
            ("en_US_POSIX", "yyyy/MM/dd")
        ]

        for (locale, format) in formats {
            formatter.locale = Locale(identifier: locale)
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }

        return nil
    }

    static func number(from value: String?) -> Double? {
        guard var value else { return nil }
        value = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !value.isEmpty else { return nil }

        if value.contains(",") && value.contains(".") {
            value = value.replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
        } else {
            value = value.replacingOccurrences(of: ",", with: ".")
        }
        return Double(value)
    }
}

private struct FinanceImportColumns {
    let date: String
    let title: String?
    let memo: String?
    let amount: String?
    let outflow: String?
    let inflow: String?
    let category: String?

    init(headerRow: [String: String], profile: FinanceRowProfile) {
        let normalizedColumns = Dictionary(uniqueKeysWithValues: headerRow.map { key, value in
            (Self.normalized(value), key)
        })

        switch profile {
        case .monee:
            date = normalizedColumns["datum"] ?? ""
            title = normalizedColumns["beschreibung"]
            memo = nil
            amount = normalizedColumns["betrag"]
            outflow = nil
            inflow = nil
            category = normalizedColumns["kategorie"]
        case .ynab:
            date = normalizedColumns["date"] ?? ""
            title = normalizedColumns["payee"]
            memo = normalizedColumns["memo"]
            amount = normalizedColumns["amount"]
            outflow = normalizedColumns["outflow"]
            inflow = normalizedColumns["inflow"]
            category = normalizedColumns["category group category"] ?? normalizedColumns["category"]
        case .generic:
            date = normalizedColumns["date"] ?? normalizedColumns["datum"] ?? normalizedColumns["buchungstag"] ?? ""
            title = normalizedColumns["description"] ?? normalizedColumns["beschreibung"] ?? normalizedColumns["payee"] ?? normalizedColumns["empfaenger"] ?? normalizedColumns["zahlungspflichtiger"] ?? normalizedColumns["verwendungszweck"]
            memo = normalizedColumns["memo"] ?? normalizedColumns["notiz"]
            amount = normalizedColumns["amount"] ?? normalizedColumns["betrag"] ?? normalizedColumns["wert"]
            outflow = normalizedColumns["outflow"] ?? normalizedColumns["ausgabe"]
            inflow = normalizedColumns["inflow"] ?? normalizedColumns["einnahme"]
            category = normalizedColumns["category"] ?? normalizedColumns["kategorie"]
        }
    }

    var isComplete: Bool {
        !date.isEmpty && (title != nil || memo != nil) && (amount != nil || outflow != nil || inflow != nil)
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

private struct FinanceJSONParser {
    private static let dateKeys = ["datum", "date", "buchungstag"]
    private static let titleKeys = ["beschreibung", "titel", "title", "description", "payee", "verwendungszweck"]
    private static let categoryKeys = ["kategorie", "category"]
    private static let amountKeys = ["betrag", "amount", "wert", "value"]
    private static let collectionKeys = ["buchungen", "transactions", "items", "data", "eintraege"]

    func parse(url: URL) throws -> [ImportedFinanceTransaction] {
        let data = try Data(contentsOf: url)

        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw FinanceImportError.invalidJSONStructure
        }

        let rows = Self.rows(in: root)
        guard !rows.isEmpty else {
            throw FinanceImportError.invalidJSONStructure
        }

        let calendar = Calendar.current
        return rows.compactMap { row in
            guard let rawDate = Self.string(in: row, keys: Self.dateKeys),
                  let date = FinanceValueParser.date(from: rawDate, calendar: calendar),
                  let amount = Self.amount(in: row) else {
                return nil
            }

            let title = Self.string(in: row, keys: Self.titleKeys) ?? ""
            guard !title.isEmpty else { return nil }

            return ImportedFinanceTransaction(
                title: title,
                amount: amount,
                date: calendar.startOfDay(for: date),
                sourceCategory: Self.string(in: row, keys: Self.categoryKeys)
            )
        }
    }

    private static func rows(in root: Any) -> [[String: Any]] {
        if let array = root as? [[String: Any]] {
            return array
        }

        guard let object = root as? [String: Any] else { return [] }

        for key in collectionKeys {
            if let match = object.first(where: { normalized($0.key) == key })?.value as? [[String: Any]] {
                return match
            }
        }

        return []
    }

    private static func amount(in row: [String: Any]) -> Double? {
        guard let value = value(in: row, keys: amountKeys) else { return nil }

        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let text = value as? String {
            return FinanceValueParser.number(from: text)
        }
        return nil
    }

    private static func string(in row: [String: Any], keys: [String]) -> String? {
        guard let value = value(in: row, keys: keys) else { return nil }

        let text: String
        if let stringValue = value as? String {
            text = stringValue
        } else if let number = value as? NSNumber {
            text = number.stringValue
        } else {
            return nil
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func value(in row: [String: Any], keys: [String]) -> Any? {
        let normalizedRow = Dictionary(row.map { (normalized($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        for key in keys {
            if let value = normalizedRow[key], !(value is NSNull) {
                return value
            }
        }
        return nil
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
    }
}

private struct CSVRecordParser {
    let text: String

    func parse() -> [[String]] {
        let delimiter = Self.delimiter(for: text)
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var isQuoted = false
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            let nextIndex = text.index(after: index)

            if character == "\"" {
                if isQuoted, nextIndex < text.endIndex, text[nextIndex] == "\"" {
                    field.append("\"")
                    index = text.index(after: nextIndex)
                    continue
                }
                isQuoted.toggle()
            } else if character == delimiter && !isQuoted {
                record.append(field)
                field = ""
            } else if character.isNewline && !isQuoted {
                // "\r\n" ist ein einzelnes Character und damit weder "\n" noch "\r".
                record.append(field)
                records.append(record)
                record = []
                field = ""
            } else {
                field.append(character)
            }

            index = nextIndex
        }

        if !field.isEmpty || !record.isEmpty {
            record.append(field)
            records.append(record)
        }

        return records.filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    }

    private static func delimiter(for text: String) -> Character {
        let firstLine = text.split(whereSeparator: { $0.isNewline }).first ?? ""
        let semicolons = firstLine.filter { $0 == ";" }.count
        let commas = firstLine.filter { $0 == "," }.count
        return semicolons > commas ? ";" : ","
    }
}

private final class SpreadsheetXMLParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private let sharedStrings: [String]
    private var rows: [[String: String]] = []
    private var currentRow: [String: String] = [:]
    private var currentCellReference: String?
    private var currentCellType: String?
    private var currentValue = ""
    private var isReadingValue = false

    init(data: Data, sharedStrings: [String]) {
        self.parser = XMLParser(data: data)
        self.sharedStrings = sharedStrings
        super.init()
        parser.delegate = self
    }

    func parse() -> [[String: String]] {
        parser.parse()
        return rows.filter { !$0.isEmpty }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            currentRow = [:]
        case "c":
            currentCellReference = attributeDict["r"].flatMap(Self.columnName(from:))
            currentCellType = attributeDict["t"]
            currentValue = ""
        case "v":
            isReadingValue = true
            currentValue = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isReadingValue {
            currentValue += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v":
            isReadingValue = false
        case "c":
            guard let currentCellReference else { return }
            currentRow[currentCellReference] = resolvedValue(currentValue, type: currentCellType)
        case "row":
            rows.append(currentRow)
        default:
            break
        }
    }

    private func resolvedValue(_ value: String, type: String?) -> String {
        guard type == "s", let index = Int(value), sharedStrings.indices.contains(index) else {
            return value
        }
        return sharedStrings[index]
    }

    nonisolated private static func columnName(from reference: String) -> String {
        String(reference.prefix { $0.isLetter })
    }
}

private final class SharedStringsXMLParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private var strings: [String] = []
    private var currentString = ""
    private var isReadingText = false

    init(data: Data) {
        self.parser = XMLParser(data: data)
        super.init()
        parser.delegate = self
    }

    func parse() -> [String] {
        parser.parse()
        return strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" {
            currentString = ""
        } else if elementName == "t" {
            isReadingText = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isReadingText {
            currentString += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" {
            isReadingText = false
        } else if elementName == "si" {
            strings.append(currentString)
        }
    }
}

private struct FinanceXLSXArchive {
    private let data: Data
    private let entries: [String: CentralDirectoryEntry]

    init(data: Data) throws {
        self.data = data
        self.entries = try Self.readCentralDirectory(from: data)
    }

    func entry(named name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard data.uint32(at: entry.localHeaderOffset) == 0x04034b50 else {
            throw FinanceImportError.invalidWorkbook
        }

        let fileNameLength = Int(data.uint16(at: entry.localHeaderOffset + 26))
        let extraFieldLength = Int(data.uint16(at: entry.localHeaderOffset + 28))
        let compressedDataOffset = entry.localHeaderOffset + 30 + fileNameLength + extraFieldLength
        let compressedData = data.subdata(in: compressedDataOffset..<(compressedDataOffset + entry.compressedSize))

        switch entry.compressionMethod {
        case 0:
            return compressedData
        case 8:
            return try compressedData.inflated(expectedSize: entry.uncompressedSize)
        default:
            throw FinanceImportError.unsupportedCompression
        }
    }

    private static func readCentralDirectory(from data: Data) throws -> [String: CentralDirectoryEntry] {
        guard let directory = endOfCentralDirectory(in: data) else {
            throw FinanceImportError.invalidWorkbook
        }

        var entries: [String: CentralDirectoryEntry] = [:]
        var offset = directory.centralDirectoryOffset
        let endOffset = directory.centralDirectoryOffset + directory.centralDirectorySize

        while offset < endOffset {
            guard data.uint32(at: offset) == 0x02014b50 else {
                throw FinanceImportError.invalidWorkbook
            }

            let compressionMethod = data.uint16(at: offset + 10)
            let compressedSize = Int(data.uint32(at: offset + 20))
            let uncompressedSize = Int(data.uint32(at: offset + 24))
            let fileNameLength = Int(data.uint16(at: offset + 28))
            let extraFieldLength = Int(data.uint16(at: offset + 30))
            let commentLength = Int(data.uint16(at: offset + 32))
            let localHeaderOffset = Int(data.uint32(at: offset + 42))
            let nameOffset = offset + 46
            let nameData = data.subdata(in: nameOffset..<(nameOffset + fileNameLength))

            guard let name = String(data: nameData, encoding: .utf8) else {
                throw FinanceImportError.invalidWorkbook
            }

            entries[name] = CentralDirectoryEntry(
                compressionMethod: compressionMethod,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            )
            offset = nameOffset + fileNameLength + extraFieldLength + commentLength
        }

        return entries
    }

    private static func endOfCentralDirectory(in data: Data) -> EndOfCentralDirectory? {
        let minimumRecordSize = 22
        guard data.count >= minimumRecordSize else { return nil }

        let lowerBound = max(0, data.count - 65_557)
        var offset = data.count - minimumRecordSize
        while offset >= lowerBound {
            if data.uint32(at: offset) == 0x06054b50 {
                return EndOfCentralDirectory(
                    centralDirectorySize: Int(data.uint32(at: offset + 12)),
                    centralDirectoryOffset: Int(data.uint32(at: offset + 16))
                )
            }
            offset -= 1
        }
        return nil
    }
}

private struct CentralDirectoryEntry {
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

private struct EndOfCentralDirectory {
    let centralDirectorySize: Int
    let centralDirectoryOffset: Int
}

private extension Data {
    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(self[offset]) |
        (UInt32(self[offset + 1]) << 8) |
        (UInt32(self[offset + 2]) << 16) |
        (UInt32(self[offset + 3]) << 24)
    }

    func inflated(expectedSize: Int) throws -> Data {
        var output = Data(count: expectedSize)
        var stream = z_stream()
        let status = inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else {
            throw FinanceImportError.invalidWorkbook
        }
        defer { inflateEnd(&stream) }

        let result: Int32 = try withUnsafeBytes { inputPointer in
            try output.withUnsafeMutableBytes { outputPointer in
                guard let inputAddress = inputPointer.baseAddress, let outputAddress = outputPointer.baseAddress else {
                    throw FinanceImportError.invalidWorkbook
                }

                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputAddress.assumingMemoryBound(to: Bytef.self))
                stream.avail_in = uInt(count)
                stream.next_out = outputAddress.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(expectedSize)
                return inflate(&stream, Z_FINISH)
            }
        }

        guard result == Z_STREAM_END else {
            throw FinanceImportError.invalidWorkbook
        }

        output.count = Int(stream.total_out)
        return output
    }
}
