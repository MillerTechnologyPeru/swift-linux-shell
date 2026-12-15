//
//  DockLaunchersTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct DockLaunchersTests {

    let installed = [
        DesktopEntry(id: "org.example.Calculator", name: "Calculator", exec: "calculator"),
        DesktopEntry(id: "org.example.Hidden", name: "Hidden", exec: "hidden", noDisplay: true),
        DesktopEntry(id: "org.example.NoCommand", name: "No Command"),
        DesktopEntry(id: "org.example.Notes", name: "Notes", exec: "notes %F"),
        DesktopEntry(id: "org.example.Terminal", name: "Terminal", exec: "terminal"),
    ]

    @Test func defaultsAreFilesSoftwareAndSettings() {
        let core = [
            DesktopEntry(id: "org.pureswift.calculator", name: "Calculator", exec: "calculator"),
            DesktopEntry(id: "org.pureswift.files", name: "Files", exec: "files"),
            DesktopEntry(id: "org.pureswift.settings", name: "Settings", exec: "settings"),
            DesktopEntry(id: "org.pureswift.software", name: "Software", exec: "software"),
        ]
        let launchers = DockLaunchers.defaults(among: installed + core)
        #expect(launchers.entries(among: core).map(\.name) == ["Files", "Software", "Settings"])
        #expect(launchers.ids == DockLaunchers.defaultIDs)
    }

    @Test func defaultsLeaveOutAppsThatCannotBeLaunched() {
        let launchers = DockLaunchers.defaults(among: installed + [
            DesktopEntry(id: "org.pureswift.files", name: "Files", exec: "files"),
            DesktopEntry(id: "org.pureswift.settings", name: "Settings", exec: "settings", noDisplay: true),
            DesktopEntry(id: "org.pureswift.software", name: "Software"),
        ])
        #expect(launchers.ids == ["org.pureswift.files"])
        #expect(DockLaunchers.defaults(among: installed).ids.isEmpty)
    }

    @Test func addsOnceAndRemoves() {
        var launchers = DockLaunchers(ids: ["org.example.Notes"])
        launchers.add("org.example.Terminal")
        launchers.add("org.example.Notes")
        #expect(launchers.ids == ["org.example.Notes", "org.example.Terminal"])
        launchers.remove("org.example.Notes")
        #expect(launchers.ids == ["org.example.Terminal"])
        #expect(!launchers.contains("org.example.Notes"))
    }

    @Test func repeatedIDsAreDropped() {
        let launchers = DockLaunchers(ids: ["a", "b", "a"])
        #expect(launchers.ids == ["a", "b"])
    }

    @Test func entriesKeepTheOrderAndSkipMissingApps() {
        let launchers = DockLaunchers(ids: ["org.example.Terminal", "org.example.Gone", "org.example.Calculator"])
        #expect(launchers.entries(among: installed).map(\.name) == ["Terminal", "Calculator"])
        // The missing app stays, in case it's installed again.
        #expect(launchers.contains("org.example.Gone"))
    }

    @Test func savesAndLoads() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cacao-dock-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = DockLaunchers.defaultFileURL(environment: ["HOME": "/nowhere", "XDG_CONFIG_HOME": directory.path])
        #expect(fileURL.path == directory.path + "/cacao/dock.json")
        #expect(DockLaunchers.load(from: fileURL) == nil)

        let launchers = DockLaunchers(ids: ["org.example.Notes", "org.example.Terminal"])
        try launchers.save(to: fileURL)
        #expect(DockLaunchers.load(from: fileURL) == launchers)
    }

    @Test func fileURLFallsBackToHome() {
        let fileURL = DockLaunchers.defaultFileURL(environment: ["HOME": "/home/user", "XDG_CONFIG_HOME": ""])
        #expect(fileURL.path == "/home/user/.config/cacao/dock.json")
    }
}

@Suite struct LauncherDragTests {

    @Test func movesToAnothersPlace() {
        var launchers = DockLaunchers(ids: ["a", "b", "c", "d"])
        launchers.move("a", toPlaceOf: "c")
        #expect(launchers.ids == ["b", "c", "a", "d"])
        launchers.move("d", toPlaceOf: "b")
        #expect(launchers.ids == ["d", "b", "c", "a"])
        launchers.move("b", toPlaceOf: "b")
        launchers.move("b", toPlaceOf: "missing")
        launchers.move("missing", toPlaceOf: "b")
        #expect(launchers.ids == ["d", "b", "c", "a"])
    }

    @Test func landsOnTheNearestPlace() {
        var drag = LauncherDrag(index: 1, count: 4, slot: 64)
        #expect(drag.target == 1)
        drag.translation = 31
        #expect(drag.target == 1)
        drag.translation = 33
        #expect(drag.target == 2)
        drag.translation = 130
        #expect(drag.target == 3)
        drag.translation = -40
        #expect(drag.target == 0)
    }

    @Test func staysInTheDock() {
        var drag = LauncherDrag(index: 1, count: 4, slot: 64, translation: 1000)
        #expect(drag.target == 3)
        #expect(drag.offset(at: 1) == 128)
        drag.translation = -1000
        #expect(drag.target == 0)
        #expect(drag.offset(at: 1) == -64)
    }

    @Test func theOnesPassedStepAside() {
        var drag = LauncherDrag(index: 1, count: 5, slot: 64, translation: 130)
        #expect((0..<5).map(drag.offset(at:)) == [0, 130, -64, -64, 0])
        drag = LauncherDrag(index: 3, count: 5, slot: 64, translation: -120)
        #expect((0..<5).map(drag.offset(at:)) == [0, 64, 64, -120, 0])
        drag.translation = 5
        #expect((0..<5).map(drag.offset(at:)) == [0, 0, 0, 5, 0])
    }
}
