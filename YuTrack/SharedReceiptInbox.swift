import Foundation
import UniformTypeIdentifiers

nonisolated enum SharedReceiptInbox {
    static let appGroupIdentifier = "group.Paul-Simon.YuTrack"
    static let folderName = "IncomingReceipts"
    static let openURL = URL(string: "yutrack://receipt")!

    static var folderURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: folderName)
    }

    @discardableResult
    static func store(data: Data, fileName: String) -> URL? {
        guard let folderURL else { return nil }

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let target = folderURL.appending(path: uniqueName(for: fileName))
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    static func pendingFiles() -> [URL] {
        guard let folderURL else { return [] }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return contents.sorted { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return left < right
        }
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func typeIdentifier(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.data.identifier
    }

    // Der Dateiname kommt vom Teilen-Blatt und ist nicht eindeutig; zwei gleich benannte Bons
    // wuerden sich sonst gegenseitig ueberschreiben, bevor die App sie abholt.
    private static func uniqueName(for fileName: String) -> String {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = trimmed.isEmpty ? "Beleg" : trimmed
        return "\(UUID().uuidString)__\(safe)"
    }

    static func displayName(for url: URL) -> String {
        let name = url.lastPathComponent
        guard let separator = name.range(of: "__") else { return name }
        return String(name[separator.upperBound...])
    }
}
