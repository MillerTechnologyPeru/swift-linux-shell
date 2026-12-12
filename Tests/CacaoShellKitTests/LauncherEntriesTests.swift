//
//  LauncherEntriesTests.swift
//  CacaoShellKitTests
//
//  Launcher entries on a private bus, from an app on another connection.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

@Test func desktopIDs() {
    #expect(LauncherEntries.desktopID(appURI: "application://firefox.desktop") == "firefox")
    #expect(LauncherEntries.desktopID(appURI: "application://org.gnome.Nautilus.desktop") == "org.gnome.Nautilus")
    #expect(LauncherEntries.desktopID(appURI: "application://") == nil)
    #expect(LauncherEntries.desktopID(appURI: "file:///usr/share/applications/firefox.desktop") == nil)
}

@Test func applicationPaths() {
    #expect(LauncherEntries.applicationPath(desktopID: "org.gnome.Nautilus")?.rawValue == "/org/gnome/Nautilus")
    #expect(LauncherEntries.applicationPath(desktopID: "org.m0k.transmission")?.rawValue == "/org/m0k/transmission")
    #expect(LauncherEntries.applicationPath(desktopID: "com.example.my-app")?.rawValue == "/com/example/my_app")
    #expect(LauncherEntries.applicationPath(desktopID: "") == nil)
    // Not a path: an app named so is left alone.
    #expect(LauncherEntries.applicationPath(desktopID: "two..dots") == nil)
}

@Test func badgeText() {
    var state = LauncherEntryState()
    #expect(state.badge == nil)
    #expect(state.isEmpty)
    state.count = 7
    #expect(state.badge == nil)
    state.isCountVisible = true
    #expect(state.badge == "7")
    state.count = 1200
    #expect(state.badge == "999+")
}

@Test func iconPicture() {
    // A PNG's signature and header: 128 pixels wide.
    let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 128, 0, 0, 0, 128]
    var state = LauncherEntryState()
    #expect(state.iconPixelWidth == nil)
    func picture(_ bytes: [UInt8]) -> DBusMessageArgument.Dictionary {
        let array = DBusMessageArgument.Array(type: .byte, bytes.map { .byte($0) })!
        let entry = DBusMessageArgument.Dictionary.Entry(key: .string("x-icon-png"), value: .variant(.init(.array(array))))
        return DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [entry])!
    }
    state.apply(picture(png))
    #expect(state.icon == png)
    #expect(state.iconPixelWidth == 128)
    #expect(!state.isEmpty)
    // Bytes that aren't a PNG aren't drawn.
    state.apply(picture([1, 2, 3]))
    #expect(state.iconPixelWidth == nil)
    // An empty picture takes it away.
    state.apply(picture([]))
    #expect(state.icon.isEmpty)
    #expect(state.isEmpty)
}

@Test func badgeWords() {
    // Words show where there's no count, and a count comes before them.
    var state = LauncherEntryState()
    let words = DBusMessageArgument.Dictionary.Entry(key: .string("x-badge-label"), value: .variant(.init(.string("New"))))
    state.apply(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [words])!)
    #expect(state.badge == "New")
    #expect(!state.isEmpty)
    state.count = 2
    state.isCountVisible = true
    #expect(state.badge == "2")
    // An empty path is no menu.
    let none = DBusMessageArgument.Dictionary.Entry(key: .string("quicklist"), value: .variant(.init(.string(""))))
    state.sender = ":1.5"
    state.apply(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [none])!)
    #expect(state.menuAddress == nil)
}

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct LauncherEntriesTests {

    /// Emits an `Update` signal, as an app does.
    private func update(_ app: DBusConnection, uri: String, _ properties: [(String, DBusMessageArgument)]) async throws {
        let entries = properties.map { DBusMessageArgument.Dictionary.Entry(key: .string($0.0), value: .variant(.init($0.1))) }
        try await app.emit(
            DBusMessage.Signal(
                path: DBusObjectPath(rawValue: "/com/canonical/unity/launcherentry/1")!,
                interface: ShellDBus.launcherEntryInterface,
                name: DBusMember(rawValue: "Update")!
            ),
            arguments: [
                .string(uri),
                .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, entries)!),
            ]
        )
    }

    /// The next snapshot that satisfies a condition, or nil after a while.
    private func next(
        _ updates: AsyncStream<[String: LauncherEntryState]>,
        where condition: @escaping @Sendable ([String: LauncherEntryState]) -> Bool
    ) async -> [String: LauncherEntryState]? {
        let waiter = Task {
            for await entries in updates where condition(entries) {
                return Optional(entries)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let entries = await waiter.value
        timeout.cancel()
        return entries
    }

    @Test func updatesMergeAndGoWithTheApp() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let dock = try await DBusConnection.connect(to: bus.address)
        let launcherEntries = LauncherEntries(connection: dock)
        let updates = try await launcherEntries.start()
        let app = try await DBusConnection.connect(to: bus.address)

        try await update(app, uri: "application://org.example.Mail.desktop", [
            ("count", .int64(3)),
            ("count-visible", .boolean(true)),
        ])
        let first = await next(updates) { $0["org.example.Mail"]?.badge == "3" }
        #expect(first != nil)

        // A later update changes only what it names.
        try await update(app, uri: "application://org.example.Mail.desktop", [
            ("progress", .double(0.25)),
            ("progress-visible", .boolean(true)),
            ("urgent", .boolean(true)),
        ])
        let second = await next(updates) { $0["org.example.Mail"]?.isUrgent == true }
        let state = try #require(second?["org.example.Mail"])
        #expect(state.badge == "3")
        #expect(state.progress == 0.25)
        #expect(state.isProgressVisible)

        // The app quits: its badge goes with it.
        await app.close()
        let gone = await next(updates) { $0["org.example.Mail"] == nil }
        #expect(gone != nil)

        await launcherEntries.stop()
        await dock.close()
    }

    @Test func anAppThatOwnsItsIDIsRunningUntilItLeaves() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let dock = try await DBusConnection.connect(to: bus.address)
        let launcherEntries = LauncherEntries(connection: dock)
        let updates = try await launcherEntries.start()
        let app = try await DBusConnection.connect(to: bus.address)
        _ = try await app.requestName(DBusBusName(rawValue: "org.example.Notes")!)

        // Nothing is known of it until it shows a window.
        #expect(await launcherEntries.entries["org.example.Notes"] == nil)
        await launcherEntries.sawWindow(appID: "org.example.Notes")
        let found = await next(updates) { $0["org.example.Notes"] != nil }
        let state = try #require(found?["org.example.Notes"])
        #expect(state.isEmpty)
        #expect(state.sender != nil)

        // An app that owns no such name, or has no name to own, gets none.
        await launcherEntries.sawWindow(appID: "org.example.Absent")
        await launcherEntries.sawWindow(appID: "notes")
        #expect(await launcherEntries.entries.keys.sorted() == ["org.example.Notes"])

        await app.close()
        let gone = await next(updates) { $0["org.example.Notes"] == nil }
        #expect(gone != nil)

        await launcherEntries.stop()
        await dock.close()
    }
}

@Suite struct LauncherMenuAddressTests {

    @Test func needsQuicklistAndSender() {
        var state = LauncherEntryState()
        #expect(state.menuAddress == nil)
        state.quicklist = DBusObjectPath(rawValue: "/com/example/Menu")
        #expect(state.menuAddress == nil)
        state.sender = ":1.42"
        #expect(state.menuAddress == LauncherMenuAddress(
            service: ":1.42",
            path: DBusObjectPath(rawValue: "/com/example/Menu")!
        ))
    }

    @Test func senderAloneIsNoMenu() {
        var state = LauncherEntryState()
        state.sender = ":1.42"
        #expect(state.menuAddress == nil)
        #expect(state.isEmpty)
    }
}
