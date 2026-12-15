//
//  DesktopClock.swift
//  CacaoShellKit
//

import DBus
import Foundation

/// How the desktop writes the time: in the menu bar and on the lock screen,
/// as the settings say.
public struct DesktopClock: Equatable, Sendable {

    public var uses24Hours: Bool

    public var showsWeekday: Bool

    public var showsDate: Bool

    public var showsSeconds: Bool

    /// The region whose way of writing dates it's in, as a locale's name:
    /// empty for the session's.
    public var region: String

    /// The time zone, where the computer says it; otherwise what the C
    /// library had when the program started.
    public var timeZone: TimeZone?

    /// The options' namespaces, to follow.
    public static let namespaces = ["org.gnome.desktop.interface", SessionLocale.regionNamespace]

    public init(options: DesktopOptions = DesktopOptions(), timeZone: TimeZone? = nil) {
        uses24Hours = options[.clockFormat] == .twentyFourHour
        showsWeekday = options[.clockShowsWeekday]
        showsDate = options[.clockShowsDate]
        showsSeconds = options[.clockShowsSeconds]
        region = options[.region]
        self.timeZone = timeZone
    }

    /// What's in the menu bar, in a date format's letters. The region has
    /// them in its own order.
    var menuBarTemplate: String {
        var parts: [String] = []
        if showsWeekday { parts.append("EEE") }
        if showsDate { parts.append("MMM d") }
        parts.append(showsSeconds ? (uses24Hours ? "H:mm:ss" : "h:mm:ss a") : timeTemplate)
        return parts.joined(separator: " ")
    }

    var timeTemplate: String {
        uses24Hours ? "H:mm" : "h:mm a"
    }

    /// The menu bar's line for a moment.
    public func menuBarText(_ date: Date) -> String {
        formatter(menuBarTemplate).string(from: date)
    }

    /// The lock screen's two lines.
    public func timeText(_ date: Date) -> String {
        formatter(timeTemplate).string(from: date)
    }

    public func dayText(_ date: Date) -> String {
        formatter("EEEE MMMM d").string(from: date)
    }

    private func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = SessionLocale.locale(region: region)
        if let timeZone { formatter.timeZone = timeZone }
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}

/// How hours are counted, by GNOME's names.
public enum ClockFormat: String, CaseIterable, Sendable, DesktopOptionValue {
    case twelveHour = "12h"
    case twentyFourHour = "24h"
}

// MARK: - The time zone

public extension DesktopClock {

    /// The clock as the settings and the computer have it: now, then each
    /// time either changes.
    static func follow() -> AsyncStream<DesktopClock> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let state = State(continuation)
            let tasks = [
                Task {
                    for await options in DesktopOptions.follow(namespaces) {
                        await state.take(options: options)
                    }
                },
                Task {
                    for await timeZone in timeZones() {
                        await state.take(timeZone: timeZone)
                    }
                },
            ]
            continuation.onTermination = { _ in tasks.forEach { $0.cancel() } }
        }
    }

    private actor State {

        private var options = DesktopOptions()

        private var timeZone: TimeZone?

        private let continuation: AsyncStream<DesktopClock>.Continuation

        init(_ continuation: AsyncStream<DesktopClock>.Continuation) {
            self.continuation = continuation
        }

        func take(options: DesktopOptions) {
            self.options = options
            continuation.yield(DesktopClock(options: options, timeZone: timeZone))
        }

        func take(timeZone: TimeZone) {
            self.timeZone = timeZone
            continuation.yield(DesktopClock(options: options, timeZone: timeZone))
        }
    }

    /// The computer's time zone from timedate1, as it changes. A program
    /// otherwise keeps the one it started with.
    private static func timeZones() -> AsyncStream<TimeZone> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                guard let connection = try? await DBusConnection.connect(to: .system) else { return }
                let properties = ObjectProperties(
                    connection: connection, service: ShellDBus.timedateName,
                    path: ShellDBus.timedatePath, interface: ShellDBus.timedateInterface
                )
                guard let changes = try? await properties.start() else { return }
                for await properties in changes {
                    if let timeZone = properties?["Timezone"]?.stringValue.flatMap(TimeZone.init(identifier:)) {
                        continuation.yield(timeZone)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
