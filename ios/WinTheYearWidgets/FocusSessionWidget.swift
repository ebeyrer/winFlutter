//
//  FocusSessionWidget.swift
//  WinTheYearWidgets
//
//  Home screen (and lock screen) widget. While an app-blocking focus
//  session runs, it counts down to the end. The app writes the session to
//  the App Group (ShieldTaskData) and reloads this widget on each change.
//

import SwiftUI
import WidgetKit

struct FocusSessionEntry: TimelineEntry {
    let date: Date
    /// Nil when no session runs at `date`.
    let endsAt: Date?
    let taskTitle: String?
}

struct FocusSessionProvider: TimelineProvider {
    func placeholder(in context: Context) -> FocusSessionEntry {
        FocusSessionEntry(
            date: Date(),
            endsAt: Date().addingTimeInterval(25 * 60),
            taskTitle: "Write the proposal"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (FocusSessionEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(currentEntry(at: Date()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FocusSessionEntry>) -> Void) {
        let now = Date()
        let entry = currentEntry(at: now)
        var entries = [entry]
        // Switch to the idle look when the session ends, even if the app
        // is not running then.
        if let endsAt = entry.endsAt {
            entries.append(FocusSessionEntry(date: endsAt, endsAt: nil, taskTitle: nil))
        }
        // The app reloads the widget when a session starts or ends.
        completion(Timeline(entries: entries, policy: .never))
    }

    private func currentEntry(at now: Date) -> FocusSessionEntry {
        guard let data = ShieldTaskData.load(),
              data.isSessionActive,
              let millis = data.sessionEndsAtMillis else {
            return FocusSessionEntry(date: now, endsAt: nil, taskTitle: nil)
        }
        let endsAt = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        guard endsAt > now else {
            return FocusSessionEntry(date: now, endsAt: nil, taskTitle: nil)
        }
        return FocusSessionEntry(date: now, endsAt: endsAt, taskTitle: data.topTaskTitle)
    }
}

struct FocusSessionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FocusSessionEntry

    var body: some View {
        content
            .widgetURL(URL(string: "wintheyear://focus"))
            .focusWidgetBackground()
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .accessoryInline:
            inline
        default:
            small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: entry.endsAt == nil ? "lock.open" : "lock.fill")
                Text("Focus")
                    .font(.headline)
            }
            .foregroundStyle(.tint)
            Spacer(minLength: 0)
            if let endsAt = entry.endsAt {
                Text(timerInterval: entry.date...endsAt, countsDown: true)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let title = entry.taskTitle, !title.isEmpty {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text("Apps blocked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No session")
                    .font(.title3.weight(.semibold))
                Text("Tap to start one")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let endsAt = entry.endsAt {
                VStack(spacing: 0) {
                    Image(systemName: "lock.fill").font(.caption2)
                    Text(timerInterval: entry.date...endsAt, countsDown: true)
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                }
                .padding(4)
            } else {
                Image(systemName: "lock.open")
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Focus", systemImage: entry.endsAt == nil ? "lock.open" : "lock.fill")
                .font(.headline)
            if let endsAt = entry.endsAt {
                Text(timerInterval: entry.date...endsAt, countsDown: true)
                    .monospacedDigit()
                if let title = entry.taskTitle, !title.isEmpty {
                    Text(title).lineLimit(1)
                }
            } else {
                Text("No session")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var inline: some View {
        if let endsAt = entry.endsAt {
            Text("Focus until \(endsAt, style: .time)")
        } else {
            Text("No focus session")
        }
    }
}

struct FocusSessionWidget: Widget {
    let kind = "FocusSessionWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FocusSessionProvider()) { entry in
            FocusSessionWidgetView(entry: entry)
        }
        .configurationDisplayName("Focus session")
        .description("Shows the time left in your focus session.")
        .supportedFamilies([
            .systemSmall,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

extension View {
    /// iOS 17 requires a container background for widgets. iOS 16 does not
    /// have the API, so it gets padding instead.
    @ViewBuilder
    func focusWidgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(.fill.tertiary, for: .widget)
        } else {
            padding()
        }
    }
}
