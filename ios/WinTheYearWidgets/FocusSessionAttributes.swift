//
//  FocusSessionAttributes.swift
//  Shared by Runner and WinTheYearWidgets
//
//  The Live Activity shown while an app-blocking focus session runs.
//

#if canImport(ActivityKit)
import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct FocusSessionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When the session started.
        var startedAt: Date
        /// When the session ends and the block comes off.
        var endsAt: Date
        /// The task the user is focusing on, if any.
        var taskTitle: String?
    }
}
#endif
