//
//  NotificationServerTests.swift
//  CacaoShellKitTests
//
//  The notification server on a private bus, with an app on another
//  connection posting and closing notifications.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct NotificationServerTests {

    /// `Notify`'s arguments.
    private func notify(
        _ app: DBusConnection,
        summary: String,
        body: String = "",
        replaces: UInt32 = 0,
        actions: [String] = [],
        urgency: UInt8? = nil,
        timeout: Int32 = -1,
        entry: String? = nil,
        isTransient: Bool = false
    ) async throws -> UInt32 {
        var hints: [DBusMessageArgument.Dictionary.Entry] = []
        if let urgency {
            hints.append(.init(key: .string("urgency"), value: .variant(.init(.byte(urgency)))))
        }
        if let entry {
            hints.append(.init(key: .string("desktop-entry"), value: .variant(.init(.string(entry)))))
        }
        if isTransient {
            hints.append(.init(key: .string("transient"), value: .variant(.init(.boolean(true)))))
        }
        let reply = try await app.callMethod(
            destination: ShellDBus.notificationsName,
            path: ShellDBus.notificationsPath,
            interface: ShellDBus.notificationsInterface,
            method: DBusMember(rawValue: "Notify")!,
            arguments: [
                .string("Tests"),
                .uint32(replaces),
                .string(""),
                .string(summary),
                .string(body),
                .array(DBusMessageArgument.Array(type: .string, actions.map { .string($0) })!),
                .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, hints)!),
                .int32(timeout),
            ]
        )
        guard case let .uint32(id)? = reply.first else {
            Issue.record("Notify returned \(reply)")
            return 0
        }
        return id
    }

    /// The next event, or nil after a while.
    private func next(_ events: AsyncStream<NotificationServer.Event>) async -> NotificationServer.Event? {
        let waiter = Task {
            for await event in events {
                return Optional(event)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let event = await waiter.value
        timeout.cancel()
        return event
    }

    /// The next signal's arguments, or nil after a while.
    private func next(_ signals: AsyncStream<DBusMessage>) async -> [DBusMessageArgument]? {
        let waiter = Task {
            for await signal in signals {
                return Optional(signal.arguments)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let arguments = await waiter.value
        timeout.cancel()
        return arguments
    }

    @Test func postReplaceAndClose() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let server = NotificationServer(connection: shell)
        #expect(try await server.start())
        let app = try await DBusConnection.connect(to: bus.address)
        let closed = try await app.signals(
            interface: ShellDBus.notificationsInterface,
            member: DBusMember(rawValue: "NotificationClosed")!
        )

        let id = try await notify(app, summary: "Download finished", body: "report.pdf", actions: ["default", "Open", "show", "Show in Files"], urgency: 2)
        guard case let .posted(notification)? = await next(server.events) else {
            Issue.record("No notification posted")
            return
        }
        #expect(notification.id == id)
        #expect(notification.appName == "Tests")
        #expect(notification.summary == "Download finished")
        #expect(notification.body == "report.pdf")
        #expect(notification.hasDefaultAction)
        #expect(notification.buttons == [.init(key: "show", label: "Show in Files")])
        #expect(notification.urgency == .critical)

        // The same ID, with new text.
        let replaced = try await notify(app, summary: "Download finished", body: "report-2.pdf", replaces: id)
        #expect(replaced == id)
        guard case let .posted(update)? = await next(server.events) else {
            Issue.record("No update posted")
            return
        }
        #expect(update.body == "report-2.pdf")

        // The app closes it.
        try await app.callMethod(
            destination: ShellDBus.notificationsName,
            path: ShellDBus.notificationsPath,
            interface: ShellDBus.notificationsInterface,
            method: DBusMember(rawValue: "CloseNotification")!,
            arguments: [.uint32(id)]
        )
        guard case let .closed(closedID)? = await next(server.events) else {
            Issue.record("Not closed")
            return
        }
        #expect(closedID == id)
        let reason = await next(closed)
        #expect(reason == [.uint32(id), .uint32(NotificationCloseReason.closedByCall.rawValue)])
        #expect(await server.open.isEmpty)

        await app.close()
        await shell.close()
    }

    /// A notification stays in the list once its banner is gone, and one
    /// its app wants gone doesn't.
    @Test func staysInTheListAfterItsBanner() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let server = NotificationServer(connection: shell)
        #expect(try await server.start())
        let app = try await DBusConnection.connect(to: bus.address)
        let mail = try await notify(app, summary: "New Mail")
        let track = try await notify(app, summary: "Now Playing", isTransient: true)
        #expect(await server.kept.map(\.id) == [track, mail])
        await server.bannerEnded(mail)
        await server.bannerEnded(track)
        #expect(await server.kept.map(\.id) == [mail])
        await server.closeAll()
        #expect(await server.kept.isEmpty)
        // The oldest go when there are many.
        for number in 0 ..< NotificationServer.limit + 3 {
            _ = try await notify(app, summary: "\(number)")
        }
        #expect(await server.kept.count == NotificationServer.limit)
        #expect(await server.kept.last?.summary == "3")
        await app.close()
        await shell.close()
    }

    @Test func followsTheRules() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let server = NotificationServer(connection: shell)
        #expect(try await server.start())
        let app = try await DBusConnection.connect(to: bus.address)
        var options = DesktopOptions()
        options[.appsWithoutNotifications] = ["ads"]
        options[.appsWithoutBanners] = ["mail"]
        options[.appsWithLockScreenDetails] = ["mail"]
        await server.follow(NotificationRules(options))

        // An app with none gets its ID, and that's all.
        #expect(try await notify(app, summary: "Buy", entry: "ads.desktop") != 0)
        #expect(await server.kept.isEmpty)

        let mail = try await notify(app, summary: "Hello", body: "Dear", entry: "mail")
        let chat = try await notify(app, summary: "Secret", entry: "chat")
        #expect(await server.kept.map(\.showsBanner) == [true, false])
        #expect(await server.kept.map(\.appID) == ["chat", "mail"])

        var shown = LockScreenNotification.follow(on: app).makeAsyncIterator()
        #expect(await shown.next() == [
            LockScreenNotification(id: chat, appName: "Tests"),
            LockScreenNotification(id: mail, appName: "Tests", summary: "Hello", body: "Dear"),
        ])

        // Do Not Disturb keeps banners and sounds back, but not what's
        // critical.
        options[.showsBanners] = false
        options[.notifiesOnLockScreen] = false
        await server.follow(NotificationRules(options))
        #expect(await shown.next() == [])
        _ = try await notify(app, summary: "Later", entry: "chat")
        _ = try await notify(app, summary: "Battery", urgency: 2, entry: "power")
        #expect(await server.kept.prefix(2).map(\.showsBanner) == [true, false])
        #expect(await server.kept.prefix(2).map(\.isSilent) == [true, true])
        await app.close()
        await shell.close()
    }

    @Test func actionInvokedClosesAsDismissed() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let server = NotificationServer(connection: shell)
        #expect(try await server.start())
        let app = try await DBusConnection.connect(to: bus.address)
        let invoked = try await app.signals(
            interface: ShellDBus.notificationsInterface,
            member: DBusMember(rawValue: "ActionInvoked")!
        )
        let closed = try await app.signals(
            interface: ShellDBus.notificationsInterface,
            member: DBusMember(rawValue: "NotificationClosed")!
        )

        let id = try await notify(app, summary: "Meeting", actions: ["join", "Join"])
        _ = await next(server.events)
        await server.invoke(id, action: "join")
        #expect(await next(invoked) == [.uint32(id), .string("join")])
        #expect(await next(closed) == [.uint32(id), .uint32(NotificationCloseReason.dismissed.rawValue)])

        await app.close()
        await shell.close()
    }

    @Test func serverInformationAndCapabilities() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        #expect(try await NotificationServer(connection: shell).start())
        let app = try await DBusConnection.connect(to: bus.address)
        let information = try await app.callMethod(
            destination: ShellDBus.notificationsName,
            path: ShellDBus.notificationsPath,
            interface: ShellDBus.notificationsInterface,
            method: DBusMember(rawValue: "GetServerInformation")!
        )
        #expect(information.last == .string("1.2"))
        let capabilities = try await app.callMethod(
            destination: ShellDBus.notificationsName,
            path: ShellDBus.notificationsPath,
            interface: ShellDBus.notificationsInterface,
            method: DBusMember(rawValue: "GetCapabilities")!
        )
        guard case let .array(names)? = capabilities.first else {
            Issue.record("No capabilities")
            return
        }
        #expect(names.compactMap(\.stringValue) == NotificationServer.capabilities)

        // A second server defers to the first.
        let other = try await DBusConnection.connect(to: bus.address)
        #expect(try await NotificationServer(connection: other).start() == false)

        await other.close()
        await app.close()
        await shell.close()
    }
}

@Test func lockScreenCountsWhatItMayNotSay() {
    let notifications = [
        LockScreenNotification(id: 4, appName: "Chat"),
        LockScreenNotification(id: 3, appName: "Mail", summary: "Hello", body: "Dear"),
        LockScreenNotification(id: 2, appName: "Chat"),
        LockScreenNotification(id: 1, appName: "Clock"),
    ]
    #expect(LockScreenNotification.lines(notifications) == [
        LockScreenNotification(id: 4, appName: "Chat", summary: "2 Notifications"),
        LockScreenNotification(id: 3, appName: "Mail", summary: "Hello", body: "Dear"),
        LockScreenNotification(id: 1, appName: "Clock", summary: "1 Notification"),
    ])
}
