//
//  YuTrackWidgetsBundle.swift
//  YuTrackWidgets
//
//  Created by Paul Simon on 06.06.26.
//

import WidgetKit
import SwiftUI

@main
struct YuTrackWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CalorieWidget()
        ShoppingWidget()
        FinanceWidget()
        AddShoppingItemControl()
        StartShoppingControl()
        AddTransactionControl()
        YuTrackWidgetsLiveActivity()
    }
}
