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
            name: "eDP-1", model: "BOE 0x0BCA", x: 1440, pixelWidth: 1920, pixelHeight: 1200,
            physicalWidth: 286, physicalHeight: 179, scale: Double(Float(4.0 / 3)), transform: 3, refresh: 60000,
            modes: [ScreenMode(width: 1920, height: 1200, refresh: 60000, isPreferred: true)],
            variableRefresh: .off, canBeTinted: true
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
        #expect(fields[7] == .double(panel.automaticScale))
        #expect(panel.scaleChoices.contains(panel.automaticScale))
        // What was added since is at the end.
        #expect(Array(fields[8 ... 12]) == [.int32(1440), .int32(0), .int32(900), .int32(1440), .uint32(60000)])
        #expect(Array(fields[14...]) == [.boolean(true), .boolean(false), .string(""), .uint32(1), .boolean(true)])
        guard case let .array(modes) = fields[13], case let .struct(mode)? = modes.first else {
            Issue.record("No modes")
            return
        }
        #expect(Array(mode) == [.int32(1920), .int32(1200), .uint32(60000), .boolean(true)])
    }

    private func request(_ method: String, _ arguments: DBusMessageArgument...) -> ScreenList.Request? {
        ScreenList.methods.first { $0.name.rawValue == method }?.request(arguments)
    }

    @Test func readsWhatIsAsked() throws {
        #expect(request("RotateScreen", .string("eDP-1"), .uint32(270)) == .change("eDP-1", .rotation(.counterclockwise)))
        #expect(request("RotateScreen", .string("eDP-1"), .uint32(45)) == nil)
        #expect(request("RotateScreen", .string("eDP-1")) == nil)
        #expect(request("ScaleScreen", .string("eDP-1"), .double(1.5)) == .change("eDP-1", .scale(1.5)))
        #expect(request("SetScreenMode", .string("DP-1"), .int32(1920), .int32(1080), .uint32(59940))
            == .change("DP-1", .mode(ScreenMode(width: 1920, height: 1080, refresh: 59940))))
        #expect(request("TurnScreen", .string("DP-1"), .boolean(false)) == .change("DP-1", .on(false)))
        #expect(request("SetPrimaryScreen", .string("DP-1")) == .change("DP-1", .primary))
        #expect(request("MirrorScreen", .string("DP-1"), .string("eDP-1")) == .change("DP-1", .mirrored("eDP-1")))
        #expect(request("MirrorScreen", .string("DP-1"), .string("")) == .change("DP-1", .mirrored(nil)))
        #expect(request("SetScreenVariableRefresh", .string("DP-1"), .boolean(true)) == .change("DP-1", .variableRefresh(true)))
        let place = try #require(DBusMessageArgument.Structure([.string("DP-1"), .int32(-1920), .int32(0)]))
        let places = try #require(DBusMessageArgument.Array(type: .struct(.init([.string, .int32, .int32])!), [.struct(place)]))
        #expect(request("MoveScreens", .array(places)) == .move([.init(name: "DP-1", x: -1920, y: 0)]))
    }

    // MARK: What they show

    private let laptop = ArrangedScreen(
        name: "eDP-1", pixelWidth: 2880, pixelHeight: 1800, physicalWidth: 302, physicalHeight: 189, scale: 2, refresh: 120_000,
        modes: [
            ScreenMode(width: 2880, height: 1800, refresh: 120_000, isPreferred: true),
            ScreenMode(width: 1920, height: 1080, refresh: 60_000),
        ],
        isPrimary: true
    )

    private let monitor = ArrangedScreen(
        name: "DP-1", x: 1440, pixelWidth: 2560, pixelHeight: 1440, physicalWidth: 597, physicalHeight: 336, refresh: 59_951,
        modes: [
            ScreenMode(width: 2560, height: 1440, refresh: 59_951, isPreferred: true),
            ScreenMode(width: 1920, height: 1080, refresh: 60_000),
            ScreenMode(width: 1920, height: 1080, refresh: 144_000),
        ],
        variableRefresh: .off
    )

    @Test func hasOneOfItsModes() throws {
        let changed = try #require(ArrangedScreen.changing("eDP-1", .mode(ScreenMode(width: 1920, height: 1080, refresh: 60_000)), in: [laptop, monitor]))
        #expect((changed[0].pixelWidth, changed[0].pixelHeight, changed[0].refresh) == (1920, 1080, 60_000))
        // Twice is too large for a desktop on it, so it's the nearest.
        #expect(changed[0].scaleChoices.contains(changed[0].scale))
        #expect(changed[1].x == changed[0].width)
        #expect(ArrangedScreen.changing("eDP-1", .mode(ScreenMode(width: 800, height: 600)), in: [laptop, monitor]) == nil)
    }

    @Test func anotherHasTheMenuBarWhenItsScreenGoesOff() throws {
        let off = try #require(ArrangedScreen.changing("eDP-1", .on(false), in: [laptop, monitor]))
        #expect(!off[0].isOn)
        #expect(!off[0].isPrimary)
        #expect(off[1].isPrimary)
        #expect((off[1].x, off[1].y) == (0, 0))
        // The last can't go off.
        #expect(ArrangedScreen.changing("DP-1", .on(false), in: off) == nil)
        let on = try #require(ArrangedScreen.changing("eDP-1", .on(true), in: off))
        #expect(on[0].isOn)
        #expect(on[0].x == 2560)
        #expect(on[1].isPrimary)
    }

    @Test func oneIsPrimary() throws {
        let changed = try #require(ArrangedScreen.changing("DP-1", .primary, in: [laptop, monitor]))
        #expect(changed.map(\.isPrimary) == [false, true])
        #expect(changed.map(\.x) == [0, 1440])
        let off = try #require(ArrangedScreen.changing("DP-1", .on(false), in: [laptop, monitor]))
        #expect(ArrangedScreen.changing("DP-1", .primary, in: off) == nil)
    }

    @Test func showsTheSameAsAnother() throws {
        let mirroring = try #require(ArrangedScreen.changing("DP-1", .mirrored("eDP-1"), in: [laptop, monitor]))
        #expect(mirroring[0] == laptop)
        // The laptop's shape isn't one of its modes, so it's fitted to it.
        #expect((mirroring[1].x, mirroring[1].y) == (0, 0))
        #expect(mirroring[1].scale == 1.6)
        #expect(mirroring[1].width == 1600)
        #expect(mirroring[1].height == 900)
        // With the same mode there's nothing around the edges.
        let same = try #require(ArrangedScreen.changing("eDP-1", .mode(ScreenMode(width: 1920, height: 1080, refresh: 60_000)), in: mirroring))
        #expect((same[1].pixelWidth, same[1].refresh) == (1920, 144_000))
        #expect((same[1].width, same[1].height) == (same[0].width, same[0].height))
        // One that's scaled to fit can't be scaled, and one can't show itself.
        #expect(ArrangedScreen.changing("DP-1", .scale(1), in: mirroring) == nil)
        #expect(ArrangedScreen.changing("eDP-1", .mirrored("eDP-1"), in: mirroring) == nil)
        #expect(ArrangedScreen.changing("eDP-1", .mirrored("DP-1"), in: mirroring) == nil)
        // The one left is its own when the one it shows goes off.
        let alone = try #require(ArrangedScreen.changing("eDP-1", .on(false), in: mirroring))
        #expect(alone[1].isShown && alone[1].isPrimary)
        #expect(alone[1].scale == 1)
        let apart = try #require(ArrangedScreen.changing("DP-1", .mirrored(nil), in: mirroring))
        #expect(apart[1].x == 1440)
        #expect(apart[1].scale == 1)
        #expect(apart[1].pixelWidth == 2560)
    }

    @Test func theRateVariesWhereItCan() throws {
        let changed = try #require(ArrangedScreen.changing("DP-1", .variableRefresh(true), in: [laptop, monitor]))
        #expect(changed[1].variableRefresh == .on)
        #expect(changed[1].placement.variableRefresh == true)
        #expect(ArrangedScreen.changing("eDP-1", .variableRefresh(true), in: [laptop, monitor]) == nil)
    }

    @Test func movesBesideOneAnother() throws {
        // On the other side, so the first corner is the monitor's.
        let moved = try #require(ArrangedScreen.moving(["DP-1": (-2560, -200)], in: [laptop, monitor]))
        #expect((moved[0].x, moved[0].y) == (2560, 200))
        #expect((moved[1].x, moved[1].y) == (0, 0))
        // Not over it, not apart, not only at a corner, and not off.
        #expect(ArrangedScreen.moving(["DP-1": (1000, 0)], in: [laptop, monitor]) == nil)
        #expect(ArrangedScreen.moving(["DP-1": (1500, 0)], in: [laptop, monitor]) == nil)
        #expect(ArrangedScreen.moving(["DP-1": (1440, 900)], in: [laptop, monitor]) == nil)
        #expect(ArrangedScreen.moving(["DP-9": (0, 0)], in: [laptop, monitor]) == nil)
    }

    @Test func allAreOnWhenNothingWasKept() throws {
        var off = laptop
        off.isOn = false
        off.isPrimary = false
        #expect(ArrangedScreen.sideBySide([off]).map(\.isOn) == [true])
        var mirroring = monitor
        mirroring.mirrored = "HDMI-A-1"
        let apart = ArrangedScreen.sideBySide([laptop, mirroring])
        #expect(apart.map(\.isShown) == [true, true])
        #expect(apart[1].x == 1440)
        // And as they were when they are already.
        #expect(ArrangedScreen.sideBySide([laptop, monitor]) == [laptop, monitor])
    }
}
