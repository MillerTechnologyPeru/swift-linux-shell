//
//  ScreenArrangementsTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct ScreenArrangementsTests {

    let desk = [
        ScreenPlacement(name: "eDP-1", x: 1920, y: 0, scale: 2),
        ScreenPlacement(name: "HDMI-A-1", x: 0, y: 0),
    ]

    @Test func keepsAnArrangementForItsScreens() {
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        #expect(arrangements.placements(for: ["eDP-1", "HDMI-A-1"]) == desk)
    }

    @Test func givesThePlacementsInTheOrderAsked() {
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        #expect(arrangements.placements(for: ["HDMI-A-1", "eDP-1"]) == desk.reversed())
    }

    @Test func otherScreensHaveNone() {
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        #expect(arrangements.placements(for: ["eDP-1"]) == nil)
        #expect(arrangements.placements(for: ["eDP-1", "DP-2"]) == nil)
        #expect(arrangements.placements(for: ["eDP-1", "HDMI-A-1", "DP-2"]) == nil)
    }

    @Test func eachSetOfScreensHasItsOwn() {
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        let alone = [ScreenPlacement(name: "eDP-1", x: 0, y: 0, scale: 1.5)]
        arrangements.keep(alone)
        #expect(arrangements.placements(for: ["eDP-1"]) == alone)
        #expect(arrangements.placements(for: ["eDP-1", "HDMI-A-1"]) == desk)
    }

    @Test func aNewArrangementReplacesTheOld() {
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        let moved = [
            ScreenPlacement(name: "HDMI-A-1", x: 0, y: 0),
            ScreenPlacement(name: "eDP-1", x: 0, y: 1080, scale: 2),
        ]
        arrangements.keep(moved)
        #expect(arrangements.placements(for: ["HDMI-A-1", "eDP-1"]) == moved)
        #expect(arrangements.arrangements.count == 1)
    }

    @Test func savesAndLoads() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("screens-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("screens.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(ScreenArrangements.load(from: file) == nil)
        var arrangements = ScreenArrangements()
        arrangements.keep(desk)
        try arrangements.save(to: file)
        #expect(ScreenArrangements.load(from: file) == arrangements)
    }

    @Test func keepsHowAScreenIsTurned() throws {
        let turned = ScreenPlacement(name: "eDP-1", x: 0, y: 0, transform: 3)
        let data = try JSONEncoder().encode(turned)
        #expect(try JSONDecoder().decode(ScreenPlacement.self, from: data) == turned)
    }

    @Test func readsAFileFromBeforeTurning() throws {
        let data = Data(#"{"arrangements": {"eDP-1": [{"name": "eDP-1", "scale": 2, "x": 0, "y": 0}]}}"#.utf8)
        let arrangements = try JSONDecoder().decode(ScreenArrangements.self, from: data)
        #expect(arrangements.placements(for: ["eDP-1"]) == [ScreenPlacement(name: "eDP-1", x: 0, y: 0, scale: 2, transform: nil)])
        // A panel mounted sideways stays the right way up.
        let panel = ScreenPlacement(name: "eDP-1", x: 0, y: 0, transform: 3)
        #expect(arrangements.placements(matching: [panel])?.first?.transform == 3)
    }

    @Test func keepsWhatAScreenShows() throws {
        let monitor = ScreenPlacement(
            name: "DP-1", x: 0, y: 0, mode: ScreenMode(width: 1920, height: 1080, refresh: 144_000),
            isOn: true, isPrimary: true, variableRefresh: true
        )
        let television = ScreenPlacement(name: "HDMI-A-1", x: 0, y: 0, isOn: true, isPrimary: false, mirrored: "DP-1", variableRefresh: false)
        let panel = ScreenPlacement(name: "eDP-1", x: 0, y: 0, isOn: false, isPrimary: false, variableRefresh: false)
        var arrangements = ScreenArrangements()
        arrangements.keep([monitor, television, panel])
        let read = try JSONDecoder().decode(ScreenArrangements.self, from: JSONEncoder().encode(arrangements))
        #expect(read.placements(matching: [monitor, television, panel]) == [monitor, television, panel])
        // A file can't leave every screen off.
        arrangements.keep([panel])
        #expect(arrangements.placements(matching: [panel]) == nil)
    }

    @Test func anotherModelOnTheConnectorHasNone() {
        var arrangements = ScreenArrangements()
        arrangements.keep([ScreenPlacement(name: "DP-1", model: "Dell U2720Q", x: 0, y: 0, scale: 1.5)])
        let same = [ScreenPlacement(name: "DP-1", model: "Dell U2720Q", x: 0, y: 0)]
        #expect(arrangements.placements(matching: same)?.first?.scale == 1.5)
        #expect(arrangements.placements(matching: [ScreenPlacement(name: "DP-1", model: "Epson EB-1795F", x: 0, y: 0)]) == nil)
        // One kept without its model is for any.
        arrangements.keep([ScreenPlacement(name: "DP-1", x: 0, y: 0, scale: 2)])
        #expect(arrangements.placements(matching: same) == [
            ScreenPlacement(name: "DP-1", model: "Dell U2720Q", x: 0, y: 0, scale: 2, isOn: true, isPrimary: true),
        ])
    }

    @Test func theSystemHasOneForWhoeverHasNone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screens-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ScreenArrangements.fileURLs(environment: [
            "HOME": folder.path + "/home",
            "XDG_CONFIG_DIRS": folder.path + "/xdg",
        ])
        #expect(files.map(\.path) == [folder.path + "/home/.config/cacao/screens.json", folder.path + "/xdg/cacao/screens.json"])
        #expect(ScreenArrangements.fileURLs(environment: ["HOME": "/home/me"]).last?.path == "/etc/xdg/cacao/screens.json")
        let screen = [ScreenPlacement(name: "eDP-1", x: 0, y: 0)]
        #expect(ScreenArrangements.kept(for: screen, in: files) == nil)
        var arrangements = ScreenArrangements()
        arrangements.keep([ScreenPlacement(name: "eDP-1", x: 0, y: 0, scale: 2)])
        try arrangements.save(to: files[1])
        #expect(ScreenArrangements.kept(for: screen, in: files)?.first?.scale == 2)
        arrangements.keep([ScreenPlacement(name: "eDP-1", x: 0, y: 0, scale: 1.25)])
        try arrangements.save(to: files[0])
        #expect(ScreenArrangements.kept(for: screen, in: files)?.first?.scale == 1.25)
    }

    @Test func theFileIsInTheConfigFolder() {
        let url = ScreenArrangements.defaultFileURL(environment: ["HOME": "/home/me", "XDG_CONFIG_HOME": "/tmp/config"])
        #expect(url.path == "/tmp/config/cacao/screens.json")
        let fallback = ScreenArrangements.defaultFileURL(environment: ["HOME": "/home/me"])
        #expect(fallback.path == "/home/me/.config/cacao/screens.json")
    }
}
