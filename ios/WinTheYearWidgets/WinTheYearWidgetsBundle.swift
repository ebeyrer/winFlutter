//
//  WinTheYearWidgetsBundle.swift
//  WinTheYearWidgets
//

import SwiftUI
import WidgetKit

@main
struct WinTheYearWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FocusSessionWidget()
        if #available(iOS 16.2, *) {
            FocusSessionLiveActivity()
        }
    }
}
