//
//  PointerSettingsTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct PointerSettingsTests {

    private let touchpad = PointerSettings.touchpadNamespace

    private func take(_ value: PortalValue, _ key: String, of namespace: String? = nil, into settings: inout PointerSettings) -> Bool {
        settings.take(value, namespace: namespace ?? touchpad, key: key)
    }

    /// What's served can be taken again, so nothing is lost on the way to
    /// the window server.
    @Test func everyKeyIsServedAndTaken() {
        let changed = PointerSettings(
            primaryButtonIsRight: true,
            mouseSpeed: -0.5,
            mouseAcceleration: .off,
            mouseScrollsNaturally: true,
            touchpadUse: .withoutMouse,
            touchpadSpeed: 0.25,
            touchpadAcceleration: .on,
            touchpadScrollsNaturally: false,
            tapToClick: false,
            disabledWhileTyping: false,
            scrollMethod: .edge,
            clickMethod: .areas,
            pointingStickSpeed: 1,
            pointingStickAcceleration: .off
        )
        var taken = PointerSettings()
        for (namespace, values) in changed.portalValues {
            for (key, value) in values {
                let isTaken = taken.take(value, namespace: namespace, key: key)
                #expect(isTaken, "\(namespace) \(key)")
            }
        }
        #expect(taken == changed)
    }

    @Test func oneScrollMethodAtATime() {
        var settings = PointerSettings()
        #expect(settings.scrollMethod == .twoFingers)
        settings.take(.bool(true), namespace: touchpad, key: "edge-scrolling-enabled")
        #expect(settings.scrollMethod == .edge)
        // Already off, so nothing changes.
        settings.take(.bool(false), namespace: touchpad, key: "two-finger-scrolling-enabled")
        #expect(settings.scrollMethod == .edge)
        settings.take(.bool(false), namespace: touchpad, key: "edge-scrolling-enabled")
        #expect(settings.scrollMethod == .none)
    }

    @Test func refusesWhatAKeyCannotHave() {
        var settings = PointerSettings()
        #expect(!take(.string("fastest"), "accel-profile", into: &settings))
        #expect(!take(.double(.nan), "speed", into: &settings))
        #expect(!take(.bool(true), "speed", into: &settings))
        #expect(!take(.bool(true), "tap-to-click", of: "org.gnome.desktop.interface", into: &settings))
        #expect(settings == PointerSettings())
        // Too fast is as fast as it goes.
        #expect(take(.double(7), "speed", into: &settings))
        #expect(settings.touchpadSpeed == 1)
    }

    @Test func savedSettingsWithoutAKeyTakeItsDefault() throws {
        let saved = Data(#"{"mouseSpeed": 0.5, "clickMethod": "areas"}"#.utf8)
        let settings = try JSONDecoder().decode(PointerSettings.self, from: saved)
        #expect(settings == PointerSettings(mouseSpeed: 0.5, clickMethod: .areas))
        let all = try JSONDecoder().decode(AppearanceSettings.self, from: Data("{}".utf8))
        #expect(all.pointers == PointerSettings())
    }

    @Test func theWindowServerTakesThem() {
        var settings = WindowServerSettings()
        #expect(settings.take(.bool(false), namespace: touchpad, key: "tap-to-click") == .pointers)
        #expect(!settings.pointers.tapToClick)
        #expect(settings.take(.string("?"), namespace: touchpad, key: "click-method") == nil)
    }

    @Test func kindsOfDeviceCrossTheBus() {
        let arguments = PointingDevices.arguments(for: [.touchpad, .mouse])
        #expect(arguments.map { String($0.type) } == ["as"])
        #expect(arguments.first.flatMap(PortalValue.init) == .strings(["mouse", "touchpad"]))
    }
}
