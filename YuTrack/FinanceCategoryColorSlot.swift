import Foundation

nonisolated enum FinanceCategoryColorSlot {
    static let slotCount = 16
    static let baseColorCount = 4

    static func slot(for categoryName: String, in order: [String]) -> Int {
        let key = normalized(categoryName)
        if let index = order.firstIndex(where: { normalized($0) == key }) {
            return index % slotCount
        }
        let offset = Int(stableHash(key) % UInt64(slotCount))
        return (order.count + offset) % slotCount
    }

    static func baseColorIndex(forSlot slot: Int) -> Int {
        slot % baseColorCount
    }

    static func cycle(forSlot slot: Int) -> Int {
        (slot / baseColorCount) % (slotCount / baseColorCount)
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // Swifts `hashValue` ist pro Prozessstart randomisiert - die Farbe einer geloeschten Kategorie
    // wechselte damit bei jedem App-Start. Deshalb ein eigener, stabiler Hash (FNV-1a).
    private static func stableHash(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
