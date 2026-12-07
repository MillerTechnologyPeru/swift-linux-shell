//
//  PowerModesTests.swift
//  CacaoShellKitTests
//

import DBus
import Testing
@testable import CacaoShellKit

/// `Profiles` as power-profiles-daemon has it: `aa{sv}`.
private func profiles(_ names: [String]) -> DBusMessageArgument {
    let type = DBusSignature.ValueType.dictionary(DBusSignature.DictionaryType(key: .string, value: .variant)!)
    let elements = names.map { name in
        DBusMessageArgument.dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [
            .init(key: .string("Profile"), value: .variant(.init(.string(name)))),
            .init(key: .string("Driver"), value: .variant(.init(.string("placeholder")))),
        ])!)
    }
    return .array(DBusMessageArgument.Array(type: type, elements)!)
}

@Test func computerWithoutPowerModes() {
    #expect(PowerModes().modes.isEmpty)
    #expect(!PowerModes().hasChoice)
    #expect(!PowerModes(properties: [:]).hasChoice)
    #expect(PowerModes(properties: [:]).active == nil)
}

@Test func powerModesInOrder() {
    // In whatever order the daemon lists them, and without what isn't known.
    let modes = PowerModes(properties: [
        "Profiles": profiles(["performance", "power-saver", "turbo", "balanced"]),
        "ActiveProfile": .string("balanced"),
        "PerformanceDegraded": .string(""),
    ])
    #expect(modes.modes == [.powerSaver, .balanced, .performance])
    #expect(modes.active == .balanced)
    #expect(modes.hasChoice)
    #expect(modes.modes.map(\.title) == ["Low Power", "Balanced", "High Performance"])
    #expect(modes.degradedTitle == nil)
}

@Test func computerWithTwoPowerModes() {
    // A virtual machine: no faster mode.
    let modes = PowerModes(properties: [
        "Profiles": profiles(["power-saver", "balanced"]),
        "ActiveProfile": .string("power-saver"),
    ])
    #expect(modes.modes == [.powerSaver, .balanced])
    #expect(modes.active == .powerSaver)
    #expect(modes.hasChoice)
    #expect(!PowerModes(properties: ["Profiles": profiles(["balanced"]), "ActiveProfile": .string("balanced")]).hasChoice)
}

@Test func powerModeHeldBack() {
    var modes = PowerModes(properties: [
        "Profiles": profiles(["power-saver", "balanced", "performance"]),
        "ActiveProfile": .string("performance"),
        "PerformanceDegraded": .string("high-operating-temperature"),
    ])
    #expect(modes.degradedTitle == "Slowed: Too Warm")
    modes.degraded = "lap-detected"
    #expect(modes.degradedTitle == "Slowed: On a Lap")
    // Only said of the fastest mode.
    modes.active = .balanced
    #expect(modes.degradedTitle == nil)
}
