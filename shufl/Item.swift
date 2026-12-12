//
//  Item.swift
//  shufl
//
//  Created by Daniel Alessandro Aguilar Chombo on 11/12/26.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
