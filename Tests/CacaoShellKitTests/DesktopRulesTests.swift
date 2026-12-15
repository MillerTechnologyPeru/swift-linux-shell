//
//  DesktopRulesTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

/// What's done when the computer is left unused, how windows tile, how many
/// spaces there are, and how bright its lights are.
@Suite struct DesktopRulesTests {

    private func steps(_ schedule: IdleSchedule) -> [String] {
        schedule.steps.map { "\($0.step) \($0.after)" }
    }

    @Test func screensDimThenTurnOff() {
        #expect(steps(IdleSchedule(screenOffDelay: 300)) == ["dim 270", "screensOff 300"])
        #expect(steps(IdleSchedule(screenOffDelay: 60)) == ["dim 48", "screensOff 60"])
        #expect(steps(IdleSchedule(screenOffDelay: 0)).isEmpty)
        var options = DesktopOptions()
        options[.dimsWhenIdle] = false
        #expect(steps(IdleSchedule(options: options, screenOffDelay: 300)) == ["screensOff 300"])
    }

    @Test func aComputerOnItsBatterySleeps() {
        #expect(steps(IdleSchedule(screenOffDelay: 300, isOnBattery: true)) == ["dim 270", "screensOff 300", "sleep 900"])
        var options = DesktopOptions()
        options[.sleepDelayOnBattery] = 120
        #expect(steps(IdleSchedule(options: options, screenOffDelay: 300, isOnBattery: true)) == ["sleep 120"])
        options[.idleActionOnPower] = .suspend
        #expect(steps(IdleSchedule(options: options)) == ["sleep 900"])
    }

    @Test func aLowBatterySavesPower() {
        var battery = BatteryState()
        battery.isPresent = true
        battery.percentage = 15
        battery.charge = .discharging
        #expect(PowerOptions.savesPower(for: battery, options: DesktopOptions()))
        battery.charge = .charging
        #expect(!PowerOptions.savesPower(for: battery, options: DesktopOptions()))
        battery.charge = .discharging
        battery.percentage = 21
        #expect(!PowerOptions.savesPower(for: battery, options: DesktopOptions()))
    }

    private let screen = WindowTile.Area(x: 1280, y: 0, width: 1280, height: 720)

    private let area = WindowTile.Area(x: 1280, y: 28, width: 1281, height: 612)

    @Test func windowsTileAtEdges() {
        #expect(WindowTile(x: 1281, y: 300, in: screen) == .left)
        #expect(WindowTile(x: 2558, y: 300, in: screen) == .right)
        #expect(WindowTile(x: 1281, y: 2, in: screen) == .whole)
        #expect(WindowTile(x: 1500, y: 300, in: screen) == nil)
        #expect(WindowTile(x: 1500, y: 719, in: screen) == nil)
    }

    @Test func halvesMakeTheWhole() {
        #expect(WindowTile.left.frame(in: area) == .init(x: 1280, y: 28, width: 640, height: 612))
        #expect(WindowTile.right.frame(in: area) == .init(x: 1920, y: 28, width: 641, height: 612))
        #expect(WindowTile.whole.frame(in: area) == area)
    }

    @Test func aWindowDraggedAwayStaysUnderThePointer() {
        let frame = WindowTile.detached((width: 400, height: 300), from: .init(x: 0, y: 28, width: 1000, height: 600), x: 750, y: 40)
        #expect(frame == .init(x: 450, y: 28, width: 400, height: 300))
    }

    @Test func spaces() {
        #expect(SpaceRules(DesktopOptions()).count(used: [0, 9], current: 0) == 4)
        var options = DesktopOptions()
        options[.spaceCount] = 99
        #expect(SpaceRules(options).fixedCount == SpaceRules.most)
        options[.spacesAreDynamic] = true
        let rules = SpaceRules(options)
        #expect(rules.count(used: [], current: 0) == 1)
        #expect(rules.count(used: [0], current: 0) == 2)
        #expect(rules.count(used: [0, 2], current: 0) == 4)
        #expect(rules.count(used: [0], current: 1) == 2)
    }

    @Test func lights() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func light(_ path: String, _ values: [String: String]) throws {
            let folder = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, value) in values {
                try (value + "\n").write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }
        #expect(Backlight.screen(in: root.path) == nil)
        try light("backlight/intel_backlight", ["type": "raw", "brightness": "9600", "max_brightness": "19200"])
        try light("backlight/acpi_video0", ["type": "firmware", "brightness": "3", "max_brightness": "10"])
        try light("leds/input3::capslock", ["brightness": "0", "max_brightness": "1"])
        try light("leds/tpacpi::kbd_backlight", ["brightness": "1", "max_brightness": "2"])
        let screen = try #require(Backlight.screen(in: root.path))
        #expect(screen.name == "acpi_video0")
        #expect(screen.stepped(up: true) == 4)
        #expect(screen.brightness(at: 0) == 1)
        let keyboard = try #require(Backlight.keyboard(in: root.path))
        #expect(keyboard.name == "tpacpi::kbd_backlight")
        #expect(keyboard.stepped(up: false) == 0)
        let fine = Backlight(subsystem: "backlight", name: "x", brightness: 9600, maximum: 19200)
        #expect(fine.stepped(up: true) == 10560)
        #expect(fine.brightness(at: 0) == 192)
    }
}
