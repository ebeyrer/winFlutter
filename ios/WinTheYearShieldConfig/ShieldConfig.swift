//
//  ShieldConfig.swift
//  WinTheYearShieldConfig
//
//  Lightweight model used by ShieldConfigurationExtension to populate shield UI.
//  If your main app provides a shared configuration, replace the `load()` implementation
//  to read from App Group container or ManagedSettings communication as appropriate.
//

import Foundation

public struct ShieldConfig: Codable, Sendable {
    public struct Task: Codable, Sendable {
        public let title: String
        public init(title: String) { self.title = title }
    }

    // Headline shown at the top of the shield
    public let currentHeadline: String

    // Intro that precedes the featured task in the subtitle body
    public let currentTaskIntro: String

    // Closer that follows the featured task in the subtitle body
    public let currentCloser: String

    // The task to feature prominently
    public let featuredTask: Task?

    // Any remaining tasks (not directly displayed here but used for logic)
    public let incompleteTasks: [Task]

    public init(currentHeadline: String,
                currentTaskIntro: String,
                currentCloser: String,
                featuredTask: Task?,
                incompleteTasks: [Task]) {
        self.currentHeadline = currentHeadline
        self.currentTaskIntro = currentTaskIntro
        self.currentCloser = currentCloser
        self.featuredTask = featuredTask
        self.incompleteTasks = incompleteTasks
    }
}

public extension ShieldConfig {
    /// Attempts to load a shared configuration for the shield.
    /// Replace this stub with real loading from an App Group or other shared storage if available.
    static func load() -> ShieldConfig? {
        guard let taskData = ShieldTaskData.load(), taskData.isSessionActive else {
            return nil
        }

        let headline = ShieldTaskData.cheekyHeadline()
        let closer = ShieldTaskData.closerMessage()
        let featuredTask = taskData.topTaskTitle.map { Task(title: $0) }

        return ShieldConfig(
            currentHeadline: headline,
            currentTaskIntro: "While you're here… how about tackling this next?",
            currentCloser: closer,
            featuredTask: featuredTask,
            incompleteTasks: []
        )
    }
}
