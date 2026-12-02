//
//  BatteryStateTests.swift
//  CacaoShellKitTests
//
//  The battery from UPower's display device, read from a device of the
//  tests' own on a private bus.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

@Test func computerWithoutABattery() {
    #expect(!BatteryState().isPresent)
    #expect(!BatteryState(properties: [:]).isPresent)
    // The display device of a desktop: there, but of no type.
    let desktop = BatteryState(properties: [
        "IsPresent": .boolean(false),
        "Type": .uint32(0),
        "Percentage": .double(0),
        "State": .uint32(0),
    ])
    #expect(!desktop.isPresent)
    // A mouse's battery isn't the computer's.
    #expect(!BatteryState(properties: ["IsPresent": .boolean(true), "Type": .uint32(5)]).isPresent)
}

@Test func batteryOnItsOwn() {
    let battery = BatteryState(properties: [
        "IsPresent": .boolean(true),
        "Type": .uint32(2),
        "Percentage": .double(64.4),
        "State": .uint32(2),
        "TimeToEmpty": .int64(2 * 3600 + 5 * 60),
        "TimeToFull": .int64(0),
    ])
    #expect(battery.isPresent)
    #expect(battery.charge == .discharging)
    #expect(!battery.isOnPowerAdapter)
    #expect(battery.symbolName == "battery.75")
    #expect(battery.title == "Battery: 64%")
    #expect(battery.sourceTitle == "Power Source: Battery")
    #expect(battery.timeTitle == "2:05 Remaining")
}

@Test func batteryOnThePowerAdapter() {
    var battery = BatteryState(properties: [
        "IsPresent": .boolean(true),
        "Type": .uint32(2),
        "Percentage": .double(30),
        "State": .uint32(1),
        "TimeToFull": .int64(45 * 60),
    ])
    #expect(battery.isOnPowerAdapter)
    #expect(battery.symbolName == "battery.25")
    #expect(battery.sourceTitle == "Power Source: Power Adapter")
    #expect(battery.timeTitle == "0:45 Until Full")
    battery.charge = .full
    #expect(battery.isOnPowerAdapter)
    #expect(battery.timeTitle == "Fully Charged")
    // No estimate yet.
    battery.charge = .charging
    battery.secondsToFull = 0
    #expect(battery.timeTitle == nil)
}

@Test func batterySymbols() {
    var battery = BatteryState()
    let symbols: [(Double, String)] = [
        (100, "battery.100"), (88, "battery.100"), (87, "battery.75"), (63, "battery.75"),
        (62, "battery.50"), (38, "battery.50"), (37, "battery.25"), (13, "battery.25"),
        (12, "battery.0"), (0, "battery.0"),
    ]
    for (percentage, symbol) in symbols {
        battery.percentage = percentage
        #expect(battery.symbolName == symbol)
    }
}

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct ObjectPropertiesTests {

    /// The next properties that satisfy a condition, or nil after a while.
    private func next(
        _ updates: AsyncStream<ObjectProperties.Properties?>,
        where condition: @escaping @Sendable (BatteryState) -> Bool
    ) async -> BatteryState? {
        let waiter = Task {
            for await properties in updates {
                let battery = BatteryState(properties: properties ?? [:])
                if condition(battery) {
                    return Optional(battery)
                }
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let battery = await waiter.value
        timeout.cancel()
        return battery
    }

    /// Serves a display device as UPower does.
    private func serveBattery(on address: String, percentage: Double) async throws -> FakeObject {
        let connection = try await DBusConnection.connect(to: address)
        let device = await FakeObject(
            on: connection,
            path: ShellDBus.upowerDisplayDevicePath,
            interface: ShellDBus.upowerDeviceInterface,
            properties: [
                "IsPresent": .boolean(true),
                "Type": .uint32(2),
                "Percentage": .double(percentage),
                "State": .uint32(2),
                "TimeToEmpty": .int64(3600),
                "TimeToFull": .int64(0),
            ]
        )
        #expect(try await connection.requestName(ShellDBus.upowerName) == .primaryOwner)
        return device
    }

    private func follow(_ connection: DBusConnection) -> ObjectProperties {
        ObjectProperties(
            connection: connection,
            service: ShellDBus.upowerName,
            path: ShellDBus.upowerDisplayDevicePath,
            interface: ShellDBus.upowerDeviceInterface
        )
    }

    @Test func readsThenFollowsChanges() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let device = try await serveBattery(on: bus.address, percentage: 80)
        let shell = try await DBusConnection.connect(to: bus.address)
        let properties = follow(shell)
        let updates = try await properties.start()

        let first = await next(updates) { $0.isPresent }
        #expect(first?.title == "Battery: 80%")
        #expect(first?.isOnPowerAdapter == false)

        // Plugged in.
        try await device.set(["State": .uint32(1), "TimeToFull": .int64(1800), "TimeToEmpty": .int64(0)])
        let charging = await next(updates) { $0.isOnPowerAdapter }
        #expect(charging?.title == "Battery: 80%")
        #expect(charging?.timeTitle == "0:30 Until Full")

        try await device.set(["Percentage": .double(81)])
        #expect(await next(updates) { $0.percentage == 81 } != nil)
        await properties.stop()
    }

    @Test func serviceComesAndGoes() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let shell = try await DBusConnection.connect(to: bus.address)
        let properties = follow(shell)
        let updates = try await properties.start()
        // Nothing serves the battery yet.
        #expect(await properties.properties == nil)

        let device = try await serveBattery(on: bus.address, percentage: 55)
        #expect(await next(updates) { $0.isPresent }?.title == "Battery: 55%")

        // The service stops: the battery goes with it.
        await device.connection.close()
        #expect(await next(updates) { !$0.isPresent } != nil)
        #expect(await properties.properties == nil)
        await properties.stop()
    }
}
