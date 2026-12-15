//
//  LockScreenNotification.swift
//  CacaoShellKit
//

import DBus

/// A notification as the lock screen may show it: without what it says,
/// unless the settings allow that for its app.
public struct LockScreenNotification: Identifiable, Equatable, Sendable {

    public var id: UInt32

    public var appName: String

    /// Empty when only the app may be shown, as is `body`.
    public var summary: String

    public var body: String

    public init(id: UInt32, appName: String, summary: String = "", body: String = "") {
        self.id = id
        self.appName = appName
        self.summary = summary
        self.body = body
    }

    /// The lines to show: one for each that says something, and one for
    /// each app with others, saying how many.
    public static func lines(_ notifications: [LockScreenNotification]) -> [LockScreenNotification] {
        var lines: [LockScreenNotification] = []
        var counted = Set<String>()
        for notification in notifications {
            guard notification.summary.isEmpty else {
                lines.append(notification)
                continue
            }
            guard counted.insert(notification.appName).inserted else { continue }
            let count = notifications.count { $0.appName == notification.appName && $0.summary.isEmpty }
            lines.append(LockScreenNotification(
                id: notification.id, appName: notification.appName,
                summary: count == 1 ? "1 Notification" : "\(count) Notifications"
            ))
        }
        return lines
    }
}

// MARK: - The bus

extension LockScreenNotification {

    static let interface = DBusInterface(rawValue: "org.pureswift.Cacao.Notifications1")!

    static let method = DBusMember(rawValue: "GetLockScreenNotifications")!

    /// Each one's ID, app, summary and body.
    static let signature = DBusSignature(rawValue: "a(usss)")!

    static let changed = DBusMessage.Signal(
        path: ShellDBus.notificationsPath,
        interface: interface,
        name: DBusMember(rawValue: "LockScreenNotificationsChanged")!
    )

    static func argument(_ notifications: [LockScreenNotification]) -> DBusMessageArgument {
        .array(DBusMessageArgument.Array(
            type: .struct(.init([.uint32, .string, .string, .string])!),
            notifications.map {
                .struct(.init([.uint32($0.id), .string($0.appName), .string($0.summary), .string($0.body)])!)
            }
        )!)
    }

    static func notifications(_ argument: DBusMessageArgument?) -> [LockScreenNotification] {
        guard case let .array(items)? = argument else { return [] }
        return items.compactMap { item in
            guard case let .struct(fields) = item, fields.count == 4,
                  case let .uint32(id) = fields[0],
                  let appName = fields[1].stringValue, let summary = fields[2].stringValue, let body = fields[3].stringValue
            else { return nil }
            return LockScreenNotification(id: id, appName: appName, summary: summary, body: body)
        }
    }

    /// Those the lock screen may show, now and each time they change. It
    /// ends when the connection does.
    public static func follow(on connection: DBusConnection? = nil) -> AsyncStream<[LockScreenNotification]> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                var found = connection
                if found == nil {
                    found = try? await DBusConnection.connect(to: .session)
                }
                guard let connection = found,
                      let changes = try? await connection.signals(interface: interface, member: changed.name, path: ShellDBus.notificationsPath)
                else { return }
                func read() async -> [LockScreenNotification] {
                    let reply = try? await connection.callMethod(
                        destination: ShellDBus.notificationsName,
                        path: ShellDBus.notificationsPath,
                        interface: interface,
                        method: method
                    )
                    return notifications(reply?.first)
                }
                continuation.yield(await read())
                for await _ in changes {
                    continuation.yield(await read())
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
