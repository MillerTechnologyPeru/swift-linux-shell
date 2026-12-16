//
//  ScreenCaptureTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct ScreenCaptureTests {

    @Test func screensGoAndComeBack() {
        let screens = [
            ScreenCapture.Screen(
                name: "eDP-1",
                frame: .init(x: 0, y: 0, width: 1280, height: 800),
                picture: .init(path: "/run/user/1000/cacao-screen-capture/1", width: 2560, height: 1600)
            ),
            ScreenCapture.Screen(
                name: "HDMI-A-1",
                frame: .init(x: 1280, y: 0, width: 1920, height: 1080),
                picture: .init(path: "/run/user/1000/cacao-screen-capture/2", width: 1920, height: 1080)
            ),
        ]
        #expect(ScreenCapture.screens(ScreenCapture.arguments(for: screens)) == screens)
        #expect(screens[0].scale == 2)
        #expect(screens[1].scale == 1)
    }

    @Test func windowsGoAndComeBack() {
        let windows = [
            ScreenCapture.Window(id: 7, appID: "foot", title: "~", frame: .init(x: 24, y: 24, width: 696, height: 532)),
        ]
        #expect(ScreenCapture.windows(ScreenCapture.arguments(for: windows)) == windows)
        #expect(ScreenCapture.windows([]) == nil)
    }

    @Test func picturesGoAndComeBack() {
        let picture = ScreenCapture.Picture(path: "/tmp/p", width: 3, height: 4)
        #expect(ScreenCapture.picture(ScreenCapture.arguments(for: picture)) == picture)
        #expect(ScreenCapture.picture([]) == nil)
    }

    @Test func framesContainTheirTopLeft() {
        let frame = ScreenCapture.Frame(x: 10, y: 10, width: 5, height: 5)
        #expect(frame.contains(x: 10, y: 10))
        #expect(frame.contains(x: 14, y: 14))
        #expect(!frame.contains(x: 15, y: 10))
        #expect(!frame.contains(x: 9, y: 12))
    }
}
