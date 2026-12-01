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

    @Test func defaultsAreTheFirstAppsThatLaunch() {
        let launchers = DockLaunchers.defaults(among: installed, limit: 2)
        #expect(launchers.ids == ["org.example.Calculator", "org.example.Notes"])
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
