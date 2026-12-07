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

    @Test func theFileIsInTheConfigFolder() {
        let url = ScreenArrangements.defaultFileURL(environment: ["HOME": "/home/me", "XDG_CONFIG_HOME": "/tmp/config"])
        #expect(url.path == "/tmp/config/cacao/screens.json")
        let fallback = ScreenArrangements.defaultFileURL(environment: ["HOME": "/home/me"])
        #expect(fallback.path == "/home/me/.config/cacao/screens.json")
    }
}
