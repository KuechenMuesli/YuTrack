//
//  Item.swift
//  YuTrack
//
//  Created by Paul Simon on 05.06.26.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date = Date()
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
