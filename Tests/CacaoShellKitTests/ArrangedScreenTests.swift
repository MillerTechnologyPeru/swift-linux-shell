//
//  ArrangedScreenTests.swift
//  CacaoShellKitTests
//

import DBus
import Testing
@testable import CacaoShellKit

@Suite struct ArrangedScreenTests {

    private let left = ArrangedScreen(name: "eDP-1", pixelWidth: 1920, pixelHeight: 1080)
    private let right = ArrangedScreen(name: "HDMI-A-1", model: "Dell U2415", x: 1920, pixelWidth: 1920, pixelHeight: 1200)

    @Test func isAsLargeAsItsScaleAndTurnMakeIt() {
        var screen = ArrangedScreen(name: "DP-1", pixelWidth: 3840, pixelHeight: 2160, scale: 1.5, transform: 1)
        #expect((screen.width, screen.height) == (1440, 2560))
        // As the window server gives it, which keeps scales as floats.
        screen.transform = 0
        screen.scale = Double(Float(4.0 / 3))
        #expect((screen.width, screen.height) == (2880, 1620))
    }

    @Test func aPanelMountedSidewaysIsWideTheRightWayUp() throws {
        // A portrait panel in a landscape handheld.
        let panel = ArrangedScreen(name: "DSI-1", pixelWidth: 1200, pixelHeight: 1920, transform: 3, panelTransform: 3)
        #expect(panel.rotation == .none)
        #expect((panel.width, panel.height) == (1920, 1200))
        let turned = try #require(ArrangedScreen.changing("DSI-1", .rotation(.clockwise), in: [panel])).first
        #expect(turned?.transform == 2)
        #expect(turned?.width == 1200)
    }

    @Test func theScreenBesideItStaysBesideIt() throws {
        let turned = try #require(ArrangedScreen.changing("eDP-1", .rotation(.clockwise), in: [left, right]))
        #expect(turned[0].transform == 3)
        #expect((turned[0].width, turned[0].height) == (1080, 1920))
        #expect((turned[1].x, turned[1].y) == (1080, 0))
        // And back as it was.
        #expect(ArrangedScreen.changing("eDP-1", .rotation(.none), in: turned) == [left, right])

        let scaled = try #require(ArrangedScreen.changing("eDP-1", .scale(1.5), in: [left, right]))
        #expect((scaled[0].width, scaled[0].height) == (1280, 720))
        #expect((scaled[1].x, scaled[1].y) == (1280, 0))
    }

    @Test func theScreenBelowItStaysBelow() throws {
        let below = ArrangedScreen(name: "DP-1", y: 1080, pixelWidth: 1920, pixelHeight: 1080)
        let turned = try #require(ArrangedScreen.changing("eDP-1", .rotation(.counterclockwise), in: [left, below]))
        #expect((turned[1].x, turned[1].y) == (0, 1920))
    }

    @Test func aHalfTurnMovesNothing() throws {
        let turned = try #require(ArrangedScreen.changing("eDP-1", .rotation(.half), in: [left, right]))
        #expect(turned[0].rotation == .half)
        #expect((turned[0].width, turned[0].height) == (1920, 1080))
        #expect(turned[1] == right)
    }

    @Test func screensThatWouldOverlapAreSideBySide() throws {
        let tall = ArrangedScreen(name: "DP-1", x: 1920, pixelWidth: 1200, pixelHeight: 3000)
        let below = ArrangedScreen(name: "DP-2", y: 1080, pixelWidth: 1920, pixelHeight: 1080)
        let turned = try #require(ArrangedScreen.changing("eDP-1", .rotation(.clockwise), in: [left, tall, below]))
        #expect(turned.map(\.x) == [0, 3000, 1080])
        #expect(turned.map(\.y) == [0, 0, 0])
    }

    @Test func refusesWhatCannotBe() {
        #expect(ArrangedScreen.changing("DP-9", .rotation(.half), in: [left, right]) == nil)
        #expect(ArrangedScreen.changing("eDP-1", .scale(1.1), in: [left, right]) == nil)
        #expect(ArrangedScreen.changing("eDP-1", .scale(0), in: [left, right]) == nil)
    }

    @Test func crossesTheBus() {
        let panel = ArrangedScreen(
            name: "eDP-1", model: "BOE 0x0BCA", pixelWidth: 1920, pixelHeight: 1200,
            physicalWidth: 286, physicalHeight: 179, scale: Double(Float(4.0 / 3)), transform: 3
        )
        let arguments = ScreenList.arguments(for: [left, panel])
        #expect(arguments.map { String($0.type) } == [ScreenList.signature.rawValue])
        #expect(ScreenList.arguments(for: []).map { String($0.type) } == [ScreenList.signature.rawValue])
        guard case let .array(list)? = arguments.first, case let .struct(structure)? = list.last else {
            Issue.record("No screens")
            return
        }
        let fields = Array(structure)
        #expect(Array(fields.prefix(6)) == [
            .string("eDP-1"), .string("BOE 0x0BCA"), .int32(1920), .int32(1200), .uint32(90), .double(4.0 / 3),
        ])
        #expect(fields.last == .double(panel.automaticScale))
        #expect(panel.scaleChoices.contains(panel.automaticScale))
    }

    @Test func readsWhatToChange() {
        let turned = ScreenList.change(from: [.string("eDP-1"), .uint32(270)])
        #expect(turned?.name == "eDP-1")
        #expect(turned?.change == .rotation(.counterclockwise))
        #expect(ScreenList.change(from: [.string("eDP-1"), .double(1.5)])?.change == .scale(1.5))
        #expect(ScreenList.change(from: [.string("eDP-1"), .uint32(45)]) == nil)
        #expect(ScreenList.change(from: [.string("eDP-1")]) == nil)
    }
}
