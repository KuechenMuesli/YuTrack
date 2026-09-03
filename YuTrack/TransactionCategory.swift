import Foundation
import SwiftData

@Model
class TransactionCategory {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var sortOrder: Int = 0
    
    init(name: String, emoji: String, sortOrder: Int = 0) {
        self.name = name
        self.emoji = emoji
        self.sortOrder = sortOrder
    }
}
