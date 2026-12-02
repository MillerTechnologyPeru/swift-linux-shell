//
//  NetworkStateTests.swift
//  CacaoShellKitTests
//
//  The network from NetworkManager, read from a manager of the tests' own
//  on a private bus.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

private func path(_ string: String) -> DBusObjectPath {
    DBusObjectPath(rawValue: string)!
}

private func bytes(_ string: String) -> DBusMessageArgument {
    .array(DBusMessageArgument.Array(type: .byte, string.utf8.map { .byte($0) })!)
}

@Test func withoutNetworkManager() {
    let network = NetworkState(manager: nil)
    #expect(!network.isAvailable)
    #expect(network == NetworkState())
}

@Test func notConnected() {
    var network = NetworkState(manager: [
        "State": .uint32(20),
        "Connectivity": .uint32(1),
        "PrimaryConnectionType": .string(""),
        "PrimaryConnection": .objectPath(path("/")),
    ])
    #expect(network.isAvailable)
    #expect(network.link == .none)
    #expect(network.symbolName == "wifi.slash")
    #expect(network.title == "Not Connected")
    // Nothing is wrong with a connection that isn't there.
    #expect(network.detail == nil)
    network.isConnecting = true
    #expect(network.title == "Connecting…")
}

@Test func wired() {
    let network = NetworkState(
        manager: [
            "State": .uint32(70),
            "Connectivity": .uint32(4),
            "PrimaryConnectionType": .string("802-3-ethernet"),
        ],
        connection: ["Id": .string("Wired connection 1"), "Type": .string("802-3-ethernet")]
    )
    #expect(network.link == .wired)
    #expect(network.symbolName == "arrow.left.arrow.right")
    #expect(network.title == "Ethernet: Connected")
    #expect(network.detail == nil)
    #expect(network.signalTitle == nil)
}

@Test func wifi() {
    let manager: [String: DBusMessageArgument] = [
        "State": .uint32(60),
        "Connectivity": .uint32(2),
        "PrimaryConnectionType": .string("802-11-wireless"),
    ]
    let connection: [String: DBusMessageArgument] = ["Id": .string("Auto Café"), "Type": .string("802-11-wireless")]
    // Until the access point is read, the connection's name stands in.
    #expect(NetworkState(manager: manager, connection: connection).title == "Wi-Fi: Auto Café")
    #expect(NetworkState(manager: manager).title == "Wi-Fi: Connected")

    let network = NetworkState(
        manager: manager,
        connection: connection,
        accessPoint: ["Ssid": bytes("Café"), "Strength": .byte(72)]
    )
    #expect(network.link == .wifi)
    #expect(network.symbolName == "wifi")
    #expect(network.title == "Wi-Fi: Café")
    #expect(network.detail == "Sign-In Required")
    #expect(network.signalTitle == "Signal: 72%")
}

@Test func otherLinks() {
    let network = NetworkState(
        manager: [
            "State": .uint32(70),
            "Connectivity": .uint32(3),
            "PrimaryConnectionType": .string("gsm"),
        ],
        connection: ["Id": .string("Mobile"), "Type": .string("gsm")],
        // Only Wi-Fi has an access point.
        accessPoint: ["Ssid": bytes("Café"), "Strength": .byte(72)]
    )
    #expect(network.link == .other)
    #expect(network.symbolName == "globe")
    #expect(network.title == "Mobile: Connected")
    #expect(network.detail == "No Internet Access")
    #expect(network.signalTitle == nil)
}

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct NetworkMonitorTests {

    /// The next state that satisfies a condition, or nil after a while.
    private func next(
        _ updates: AsyncStream<NetworkState>,
        where condition: @escaping @Sendable (NetworkState) -> Bool
    ) async -> NetworkState? {
        let waiter = Task {
            for await state in updates where condition(state) {
                return Optional(state)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let state = await waiter.value
        timeout.cancel()
        return state
    }

    @Test func followsThePrimaryConnection() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }

        // NetworkManager on Wi-Fi, with a cable not yet plugged in.
        let service = try await DBusConnection.connect(to: bus.address)
        let wifiPath = path("/org/freedesktop/NetworkManager/ActiveConnection/1")
        let wiredPath = path("/org/freedesktop/NetworkManager/ActiveConnection/2")
        let accessPointPath = path("/org/freedesktop/NetworkManager/AccessPoint/7")
        let manager = await FakeObject(
            on: service,
            path: ShellDBus.networkManagerPath,
            interface: ShellDBus.networkManagerInterface,
            properties: [
                "State": .uint32(70),
                "Connectivity": .uint32(4),
                "PrimaryConnectionType": .string("802-11-wireless"),
                "PrimaryConnection": .objectPath(wifiPath),
            ]
        )
        _ = await FakeObject(
            on: service,
            path: wifiPath,
            interface: ShellDBus.networkActiveConnectionInterface,
            properties: [
                "Id": .string("Auto Café"),
                "Type": .string("802-11-wireless"),
                "SpecificObject": .objectPath(accessPointPath),
            ]
        )
        _ = await FakeObject(
            on: service,
            path: wiredPath,
            interface: ShellDBus.networkActiveConnectionInterface,
            properties: [
                "Id": .string("Wired connection 1"),
                "Type": .string("802-3-ethernet"),
                "SpecificObject": .objectPath(path("/")),
            ]
        )
        let accessPoint = await FakeObject(
            on: service,
            path: accessPointPath,
            interface: ShellDBus.networkAccessPointInterface,
            properties: ["Ssid": bytes("Café"), "Strength": .byte(72)]
        )
        #expect(try await service.requestName(ShellDBus.networkManagerName) == .primaryOwner)

        let shell = try await DBusConnection.connect(to: bus.address)
        let monitor = NetworkMonitor(connection: shell)
        let updates = try await monitor.start()

        let wifi = await next(updates) { $0.strength != nil }
        #expect(wifi?.title == "Wi-Fi: Café")
        #expect(wifi?.signalTitle == "Signal: 72%")
        #expect(wifi?.detail == nil)

        // The signal fades.
        try await accessPoint.set(["Strength": .byte(40)])
        #expect(await next(updates) { $0.strength == 40 } != nil)

        // The cable goes in, and the wired connection takes over.
        try await manager.set([
            "PrimaryConnectionType": .string("802-3-ethernet"),
            "PrimaryConnection": .objectPath(wiredPath),
        ])
        let wired = await next(updates) { $0.link == .wired && $0.name == "Wired connection 1" }
        #expect(wired?.title == "Ethernet: Connected")
        #expect(wired?.strength == nil)

        // The Wi-Fi it left no longer matters.
        try await accessPoint.set(["Strength": .byte(10)])

        // Everything is unplugged.
        try await manager.set([
            "State": .uint32(20),
            "Connectivity": .uint32(1),
            "PrimaryConnectionType": .string(""),
            "PrimaryConnection": .objectPath(path("/")),
        ])
        let none = await next(updates) { $0.link == .none }
        #expect(none?.title == "Not Connected")
        #expect(none?.name == nil)
        #expect(none?.strength == nil)

        // NetworkManager stops.
        await service.close()
        #expect(await next(updates) { !$0.isAvailable } != nil)
        await monitor.stop()
    }
}
