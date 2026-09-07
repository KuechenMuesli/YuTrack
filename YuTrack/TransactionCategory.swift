import Foundation
import SwiftData

@Model
class TransactionCategory {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var sortOrder: Int = 0
    // 0 heisst "kein Budget" -- ein optionaler Wert waere hier nur eine zweite Art, dasselbe zu
    // sagen, und CloudKit verlangt ohnehin einen Default.
    var monthlyBudget: Double = 0
    
    init(name: String, emoji: String, sortOrder: Int = 0, monthlyBudget: Double = 0) {
        self.name = name
        self.emoji = emoji
        self.sortOrder = sortOrder
        self.monthlyBudget = monthlyBudget
    }
}
