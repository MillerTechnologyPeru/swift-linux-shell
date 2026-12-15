//
//  AppSwitcherTests.swift
//  CacaoShellKitTests
//

import DBus
import Testing
@testable import CacaoShellKit

@Suite struct AppSwitcherTests {

    /// Windows' apps, the one focused last first.
    private let windows = ["files", "files", "terminal", "settings", "terminal"]

    @Test func startsWithTheAppUsedBefore() throws {
        let switcher = try #require(AppSwitcher(windows: windows, focused: "files"))
        #expect(switcher.apps == ["files", "terminal", "settings"])
        #expect(switcher.picked == "terminal")
    }

    @Test func startsWithTheLastUsedWhenNothingIsInFront() {
        #expect(AppSwitcher(windows: windows, focused: nil)?.picked == "files")
    }

    @Test func startsAtTheEndGoingBackwards() {
        #expect(AppSwitcher(windows: windows, focused: "files", backwards: true)?.picked == "settings")
    }

    @Test func goesAround() throws {
        var switcher = try #require(AppSwitcher(windows: windows, focused: "files"))
        switcher.move(by: 1)
        #expect(switcher.picked == "settings")
        switcher.move(by: 1)
        #expect(switcher.picked == "files")
        switcher.move(by: -1)
        #expect(switcher.picked == "settings")
    }

    @Test func oneAppIsPicked() {
        #expect(AppSwitcher(windows: ["files"], focused: "files")?.picked == "files")
    }

    @Test func noWindowsIsNoSwitching() {
        #expect(AppSwitcher(windows: [], focused: nil) == nil)
        #expect(AppSwitcher().picked == nil)
    }

    @Test func crossesTheBus() {
        let switcher = AppSwitcher(apps: ["files", "terminal"], index: 1)
        #expect(AppSwitcher(arguments: switcher.arguments) == switcher)
        #expect(switcher.arguments.map { String($0.type) }.joined() == AppSwitcher.signature.rawValue)
        #expect(AppSwitcher(arguments: AppSwitcher().arguments) == AppSwitcher())
        #expect(AppSwitcher(arguments: [.string("files")]) == nil)
    }
}
