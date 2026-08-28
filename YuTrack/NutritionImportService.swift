import Foundation
import zlib

struct ImportedNutritionDay: Hashable, Sendable {
    let date: Date
    let calories: Int
    let proteinGrams: Double
    let fatGrams: Double
    let carbohydrateGrams: Double
}

enum NutritionImportSource: String, CaseIterable, Identifiable, Sendable {
    case macroFactor = "MacroFactor"

    var id: String { rawValue }
}

enum NutritionImportError: LocalizedError {
    case invalidWorkbook
    case unsupportedCompression
    case missingWorksheet
    case missingRequiredColumns
    case noImportableRows

    var errorDescription: String? {
        switch self {
        case .invalidWorkbook:
            return String(localized: "Die Datei konnte nicht als Excel-Arbeitsmappe gelesen werden.")
        case .unsupportedCompression:
            return String(localized: "Die Excel-Datei nutzt ein nicht unterstütztes Kompressionsformat.")
        case .missingWorksheet:
            return String(localized: "In der Datei wurde kein Tabellenblatt mit MacroFactor-Daten gefunden.")
        case .missingRequiredColumns:
            return String(localized: "Die MacroFactor-Datei enthält nicht die erwarteten Spalten.")
        case .noImportableRows:
            return String(localized: "In der Datei wurden keine importierbaren Tageswerte gefunden.")
        }
    }
}

struct NutritionImportService: Sendable {
    init() {}

    func importDays(from url: URL, source: NutritionImportSource) throws -> [ImportedNutritionDay] {
        switch source {
        case .macroFactor:
            return try MacroFactorWorkbookParser().parse(url: url)
        }
    }
}

private struct MacroFactorWorkbookParser {
    init() {}

    func parse(url: URL) throws -> [ImportedNutritionDay] {
        let data = try Data(contentsOf: url)
        let archive = try XLSXArchive(data: data)
        let sharedStrings = try sharedStrings(from: archive.entry(named: "xl/sharedStrings.xml"))
        guard let worksheetData = try archive.entry(named: "xl/worksheets/sheet1.xml") else {
            throw NutritionImportError.missingWorksheet
        }

        let rows = SpreadsheetXMLParser(data: worksheetData, sharedStrings: sharedStrings).parse()
        guard let headerRow = rows.first else {
            throw NutritionImportError.missingRequiredColumns
        }

        let columns = MacroFactorColumns(headerRow: headerRow)
        guard columns.isComplete else {
            throw NutritionImportError.missingRequiredColumns
        }

        let calendar = Calendar.current
        let parsedDays = rows.dropFirst().compactMap { row -> ImportedNutritionDay? in
            guard let rawDate = row[columns.date],
                  let date = Self.date(from: rawDate, calendar: calendar),
                  let calories = Self.number(from: row[columns.calories]).map({ Int($0.rounded()) }),
                  let fat = Self.number(from: row[columns.fat]),
                  let carbohydrates = Self.number(from: row[columns.carbohydrates]),
                  let protein = Self.number(from: row[columns.protein]) else {
                return nil
            }

            return ImportedNutritionDay(
                date: calendar.startOfDay(for: date),
                calories: calories,
                proteinGrams: protein,
                fatGrams: fat,
                carbohydrateGrams: carbohydrates
            )
        }

        let importedDays = Self.combinedByDate(parsedDays)
        guard !importedDays.isEmpty else {
            throw NutritionImportError.noImportableRows
        }

        return importedDays
    }

    private func sharedStrings(from data: Data?) throws -> [String] {
        guard let data else { return [] }
        return SharedStringsXMLParser(data: data).parse()
    }

    private static func combinedByDate(_ days: [ImportedNutritionDay]) -> [ImportedNutritionDay] {
        let combined = days.reduce(into: [Date: ImportedNutritionDay]()) { result, day in
            if let existingDay = result[day.date] {
                result[day.date] = ImportedNutritionDay(
                    date: day.date,
                    calories: existingDay.calories + day.calories,
                    proteinGrams: existingDay.proteinGrams + day.proteinGrams,
                    fatGrams: existingDay.fatGrams + day.fatGrams,
                    carbohydrateGrams: existingDay.carbohydrateGrams + day.carbohydrateGrams
                )
            } else {
                result[day.date] = day
            }
        }

        return combined.values.sorted { $0.date < $1.date }
    }

    private static func date(from value: String, calendar: Calendar) -> Date? {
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
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd", "MM/dd/yyyy", "dd.MM.yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }

        return nil
    }

    private static func number(from value: String?) -> Double? {
        guard let value else { return nil }
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(normalized)
    }
}

private struct MacroFactorColumns {
    let date: String
    let calories: String
    let fat: String
    let carbohydrates: String
    let protein: String

    init(headerRow: [String: String]) {
        let normalizedColumns = Dictionary(uniqueKeysWithValues: headerRow.map { key, value in
            (Self.normalized(value), key)
        })
        date = normalizedColumns["date"] ?? ""
        calories = normalizedColumns["calories kcal"] ?? normalizedColumns["calories"] ?? ""
        fat = normalizedColumns["fat g"] ?? normalizedColumns["fat"] ?? ""
        carbohydrates = normalizedColumns["carbs g"] ?? normalizedColumns["carbs"] ?? normalizedColumns["carbohydrates g"] ?? ""
        protein = normalizedColumns["protein g"] ?? normalizedColumns["protein"] ?? ""
    }

    var isComplete: Bool {
        !date.isEmpty && !calories.isEmpty && !fat.isEmpty && !carbohydrates.isEmpty && !protein.isEmpty
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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

private struct XLSXArchive {
    private let data: Data
    private let entries: [String: CentralDirectoryEntry]

    init(data: Data) throws {
        self.data = data
        self.entries = try Self.readCentralDirectory(from: data)
    }

    func entry(named name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard data.uint32(at: entry.localHeaderOffset) == 0x04034b50 else {
            throw NutritionImportError.invalidWorkbook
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
            throw NutritionImportError.unsupportedCompression
        }
    }

    private static func readCentralDirectory(from data: Data) throws -> [String: CentralDirectoryEntry] {
        guard let directory = endOfCentralDirectory(in: data) else {
            throw NutritionImportError.invalidWorkbook
        }

        var entries: [String: CentralDirectoryEntry] = [:]
        var offset = directory.centralDirectoryOffset
        let endOffset = directory.centralDirectoryOffset + directory.centralDirectorySize

        while offset < endOffset {
            guard data.uint32(at: offset) == 0x02014b50 else {
                throw NutritionImportError.invalidWorkbook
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
                throw NutritionImportError.invalidWorkbook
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
            throw NutritionImportError.invalidWorkbook
        }
        defer { inflateEnd(&stream) }

        let result: Int32 = try withUnsafeBytes { inputPointer in
            try output.withUnsafeMutableBytes { outputPointer in
                guard let inputAddress = inputPointer.baseAddress, let outputAddress = outputPointer.baseAddress else {
                    throw NutritionImportError.invalidWorkbook
                }

                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputAddress.assumingMemoryBound(to: Bytef.self))
                stream.avail_in = uInt(count)
                stream.next_out = outputAddress.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(expectedSize)
                return inflate(&stream, Z_FINISH)
            }
        }

        guard result == Z_STREAM_END else {
            throw NutritionImportError.invalidWorkbook
        }

        output.count = Int(stream.total_out)
        return output
    }
}
