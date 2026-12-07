//
//  StatusNotifierTests.swift
//  CacaoShellKitTests
//
//  The StatusNotifierWatcher and host on a private bus, with a status item
//  of the tests' own on another connection.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

@Test func itemNames() {
    #expect(StatusNotifierWatcher.itemName(service: "org.example.App", sender: ":1.5") == "org.example.App/StatusNotifierItem")
    #expect(StatusNotifierWatcher.itemName(service: "/org/ayatana/NotificationItem/app", sender: ":1.5") == ":1.5/org/ayatana/NotificationItem/app")
    #expect(StatusNotifierWatcher.itemName(service: "not a name", sender: ":1.5") == nil)
    let split = StatusNotifierWatcher.split(":1.5/org/ayatana/NotificationItem/app")
    #expect(split?.busName.rawValue == ":1.5")
    #expect(split?.path.rawValue == "/org/ayatana/NotificationItem/app")
}

/// An item's icons as it sends them: `a(iiay)`.
private func pixmaps(_ sizes: [(width: Int32, height: Int32, pixel: [UInt8])]) -> DBusMessageArgument {
    let bytes = DBusSignature.ValueType.array(.byte)
    let type = DBusSignature.ValueType.struct(DBusSignature.StructureType([.int32, .int32, bytes])!)
    let elements = sizes.map { size -> DBusMessageArgument in
        let pixels = [[UInt8]](repeating: size.pixel, count: Int(size.width * size.height)).flatMap { $0 }
        return .struct(DBusMessageArgument.Structure([
            .int32(size.width), .int32(size.height),
            .array(DBusMessageArgument.Array(type: .byte, pixels.map { .byte($0) })!)
        ])!)
    }
    return .array(DBusMessageArgument.Array(type: type, elements)!)
}

@Test func itemPixmaps() {
    let red: [UInt8] = [0x80, 0xFF, 0x00, 0x00]
    // The smallest with two pixels to the point, for a bar 18 points tall.
    let sent = pixmaps([(64, 64, red), (16, 16, red), (48, 48, red), (22, 22, red)])
    #expect(StatusItem.Pixmap.best(of: sent, height: 18)?.height == 48)
    // Or else the largest there is.
    #expect(StatusItem.Pixmap.best(of: pixmaps([(16, 16, red), (22, 22, red)]), height: 18)?.height == 22)
    #expect(StatusItem.Pixmap.best(of: pixmaps([]), height: 18) == nil)
    #expect(StatusItem.Pixmap.best(of: nil, height: 18) == nil)
    // Alpha goes last, multiplied in.
    let pixmap = StatusItem.Pixmap(width: 1, height: 1, argb: red)
    #expect(pixmap?.premultipliedRGBA == [0x80, 0x00, 0x00, 0x80])
    // Pixels that don't fill the size aren't an icon.
    #expect(StatusItem.Pixmap(width: 2, height: 2, argb: red) == nil)
    let item = StatusNotifierHost.item(
        id: "org.example.App/StatusNotifierItem",
        busName: DBusBusName(rawValue: "org.example.App")!,
        path: DBusObjectPath(rawValue: "/StatusNotifierItem")!,
        properties: ["IconPixmap": sent, "IconThemePath": .string("/opt/app/icons")]
    )
    #expect(item.iconPixmap?.width == 48)
    #expect(item.iconThemePath == "/opt/app/icons")
    #expect(item.attentionIconPixmap == nil)
}

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct StatusNotifierTests {

    /// Counts the times an item was activated.
    actor Activations {
        var count = 0
        func add() { count += 1 }
    }

    /// Serves a status item on its own connection.
    private func serveItem(on address: String, title: String, activations: Activations) async throws -> DBusConnection {
        let connection = try await DBusConnection.connect(to: address)
        let item = DBusInterfaceImplementation(
            name: ShellDBus.statusNotifierItemInterface,
            methods: [
                .init(name: DBusMember(rawValue: "Activate")!, inputSignature: DBusSignature(rawValue: "ii")!) { _ in
                    await activations.add()
                    return []
                }
            ],
            properties: [
                .init(name: "Id", type: .string) { .string("test-item") },
                .init(name: "Title", type: .string) { .string(title) },
                .init(name: "IconName", type: .string) { .string("network-wireless") },
                .init(name: "Status", type: .string) { .string("Active") },
            ]
        )
        await connection.export(DBusExportedObject([item]), at: DBusObjectPath(rawValue: "/StatusNotifierItem")!)
        return connection
    }

    private func register(_ connection: DBusConnection, service: String) async throws {
        try await connection.callMethod(
            destination: ShellDBus.statusNotifierWatcherName,
            path: ShellDBus.statusNotifierWatcherPath,
            interface: ShellDBus.statusNotifierWatcherInterface,
            method: DBusMember(rawValue: "RegisterStatusNotifierItem")!,
            arguments: [.string(service)]
        )
    }

    /// The next snapshot that satisfies a condition, or nil after a while.
    private func next(
        _ updates: AsyncStream<[StatusItem]>,
        where condition: @escaping @Sendable ([StatusItem]) -> Bool
    ) async -> [StatusItem]? {
        let waiter = Task {
            for await items in updates where condition(items) {
                return Optional(items)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let items = await waiter.value
        timeout.cancel()
        return items
    }

    @Test func hostSeesItemsComeAndGo() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }

        // The menu bar: the watcher and the host share a connection.
        let shell = try await DBusConnection.connect(to: bus.address)
        let watcher = StatusNotifierWatcher(connection: shell)
        #expect(try await watcher.start())
        let host = StatusNotifierHost(connection: shell)
        let updates = try await host.start()

        // An item registering with its object path, as libappindicator does.
        let activations = Activations()
        let app = try await serveItem(on: bus.address, title: "Network", activations: activations)
        try await register(app, service: "/StatusNotifierItem")

        let items = await next(updates) { $0.contains { $0.title == "Network" } }
        let item = try #require(items?.first { $0.title == "Network" })
        #expect(item.itemID == "test-item")
        #expect(item.iconName == "network-wireless")
        #expect(item.status == .active)
        #expect(await watcher.hosts.count == 1)

        try await host.activate(item)
        #expect(await activations.count == 1)

        // The app quits: its item goes away.
        await app.close()
        let after = await next(updates) { items in !items.contains { $0.title == "Network" } }
        #expect(after != nil)
        #expect(await watcher.items.isEmpty)

        await host.stop()
        await watcher.stop()
        await shell.close()
    }

    /// A title the app changes, answered slowly the first time it's read,
    /// with the title it had when the read began.
    actor SlowTitle {
        var title = "Starting"
        var reads = 0
        func read() async -> String {
            reads += 1
            let value = title
            if reads == 1 {
                try? await Task.sleep(for: .milliseconds(500))
            }
            return value
        }
        func set(_ title: String) { self.title = title }
    }

    @Test func changeDuringTheFirstReadIsSeen() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let watcher = StatusNotifierWatcher(connection: shell)
        #expect(try await watcher.start())
        let host = StatusNotifierHost(connection: shell)
        let updates = try await host.start()

        let app = try await DBusConnection.connect(to: bus.address)
        let title = SlowTitle()
        let item = DBusInterfaceImplementation(
            name: ShellDBus.statusNotifierItemInterface,
            properties: [
                .init(name: "Id", type: .string) { .string("slow-item") },
                .init(name: "Title", type: .string) { .string(await title.read()) },
                .init(name: "Status", type: .string) { .string("Active") },
            ]
        )
        let path = DBusObjectPath(rawValue: "/StatusNotifierItem")!
        await app.export(DBusExportedObject([item]), at: path)
        try await register(app, service: path.rawValue)

        // While the host's first read is answered, the app retitles the
        // item and says so: the host reads it again.
        try await Task.sleep(for: .milliseconds(150))
        await title.set("Ready")
        try await app.emit(DBusMessage.Signal(path: path, interface: ShellDBus.statusNotifierItemInterface,
                                              name: DBusMember(rawValue: "NewTitle")!))
        let items = await next(updates) { $0.contains { $0.title == "Ready" } }
        #expect(items != nil)

        await app.close()
        await host.stop()
        await watcher.stop()
        await shell.close()
    }

    @Test func secondWatcherDefers() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let first = try await DBusConnection.connect(to: bus.address)
        let second = try await DBusConnection.connect(to: bus.address)
        #expect(try await StatusNotifierWatcher(connection: first).start())
        #expect(try await StatusNotifierWatcher(connection: second).start() == false)
        await second.close()
        await first.close()
    }
}
