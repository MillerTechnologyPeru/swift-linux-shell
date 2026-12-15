//
//  KeyboardLayoutTests.swift
//  CacaoShellKitTests
//

import DBus
import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct KeyboardLayoutTests {

    @Test func sourceIDs() {
        #expect(KeyboardLayout(sourceID: "us") == KeyboardLayout(layout: "us"))
        #expect(KeyboardLayout(sourceID: "de+nodeadkeys") == KeyboardLayout(layout: "de", variant: "nodeadkeys"))
        #expect(KeyboardLayout(sourceID: "us+dvorak-intl")?.sourceID == "us+dvorak-intl")
        #expect(KeyboardLayout(layout: "es").sourceID == "es")
        // Names XKB couldn't have, which would be read as more names.
        #expect(KeyboardLayout(sourceID: "") == nil)
        #expect(KeyboardLayout(sourceID: "+dvorak") == nil)
        #expect(KeyboardLayout(sourceID: "us,de") == nil)
        #expect(KeyboardLayout(sourceID: "us+a b") == nil)
    }

    @Test func layoutsAmongInputSources() {
        let layouts = KeyboardLayout.layouts(sources: [
            .init("xkb", "us"),
            .init("ibus", "anthy"),
            .init("xkb", "fr+bepo"),
            .init("xkb", "not,one"),
        ])
        #expect(layouts == [KeyboardLayout(layout: "us"), KeyboardLayout(layout: "fr", variant: "bepo")])
    }

    @Test func keymapNames() {
        let names = KeymapNames(
            layouts: [KeyboardLayout(layout: "us"), KeyboardLayout(layout: "de", variant: "nodeadkeys")],
            options: ["compose:ralt", "grp:alt_shift_toggle"]
        )
        #expect(names == KeymapNames(layout: "us,de", variant: ",nodeadkeys", options: "compose:ralt,grp:alt_shift_toggle"))
        // One layout with no variant still names its variant, so the
        // session's isn't used with it.
        #expect(KeymapNames(layouts: [KeyboardLayout(layout: "fr")], options: []) == KeymapNames(layout: "fr", variant: ""))
    }

    @Test func keymapNamesAreTheSessionsWithoutSettings() {
        #expect(KeymapNames(layouts: [], options: []) == KeymapNames())
        #expect(KeymapNames(layouts: [], options: ["caps:escape"]) == KeymapNames(options: "caps:escape"))
        // What XKB couldn't have is left out.
        let names = KeymapNames(layouts: [KeyboardLayout(layout: "us,de")], options: ["", "a,b", "caps:", "ctrl:nocaps"])
        #expect(names == KeymapNames(options: "ctrl:nocaps"))
    }

    @Test func keyRepeat() {
        #expect(KeyRepeat(repeats: true, delay: 600, interval: 40) == KeyRepeat(rate: 25, delay: 600))
        #expect(KeyRepeat(repeats: true, delay: 500, interval: 30) == KeyRepeat(rate: 33, delay: 500))
        #expect(KeyRepeat(repeats: false, delay: 500, interval: 30) == KeyRepeat(rate: 0, delay: 500))
        // Values no keyboard should have are brought into range.
        #expect(KeyRepeat(repeats: true, delay: 0, interval: 0) == KeyRepeat(rate: 1000, delay: 100))
        #expect(KeyRepeat(repeats: true, delay: 1_000_000, interval: 1_000_000) == KeyRepeat(rate: 1, delay: 5000))
    }

    @Test func settingsServeGNOMEsKeys() {
        let settings = AppearanceSettings(
            keyboardLayouts: [KeyboardLayout(layout: "us"), KeyboardLayout(layout: "de", variant: "nodeadkeys")],
            keyboardOptions: ["compose:ralt"],
            keyRepeatDelay: 300
        )
        #expect(settings.portalValue(namespace: "org.gnome.desktop.input-sources", key: "sources")
            == .stringPairs([.init("xkb", "us"), .init("xkb", "de+nodeadkeys")]))
        #expect(settings.portalValue(namespace: "org.gnome.desktop.input-sources", key: "xkb-options") == .strings(["compose:ralt"]))
        #expect(settings.portalValue(namespace: "org.gnome.desktop.peripherals.keyboard", key: "delay") == .uint32(300))
        #expect(settings.portalValue(namespace: "org.gnome.desktop.peripherals.keyboard", key: "repeat") == .bool(true))
        let changes = AppearanceSettings().changes(from: settings)
        #expect(changes.map { "\($0.namespace) \($0.key)" } == [
            "org.gnome.desktop.input-sources sources",
            "org.gnome.desktop.input-sources xkb-options",
            "org.gnome.desktop.peripherals.keyboard delay",
        ])
    }

    @Test func portalValuesCrossTheBus() {
        let values: [PortalValue] = [
            .uint32(7), .int32(-7), .double(-0.5), .string("Cacao"), .bool(true), .color(0.25, 0.5, 1),
            .strings(["a", "b"]), .strings([]),
            .stringPairs([.init("xkb", "us")]), .stringPairs([]),
        ]
        for value in values {
            #expect(PortalValue(value.messageArgument) == value)
            #expect(PortalValue(value.variant) == value)
            #expect(PortalValue(.variant(DBusMessageArgument.Variant(value.variant))) == value)
        }
        #expect(String(PortalValue.strings([]).messageArgument.type) == "as")
        #expect(String(PortalValue.stringPairs([]).messageArgument.type) == "a(ss)")
        // Types the portal's values don't have.
        #expect(PortalValue(.byte(1)) == nil)
        #expect(PortalValue(.array(DBusMessageArgument.Array(type: .uint32, [.uint32(1)])!)) == nil)
        #expect(PortalValue(.struct(DBusMessageArgument.Structure([.double(1), .double(2)])!)) == nil)
    }
}

@Suite struct WindowServerSettingsTests {

    @Test func takesTheKeysItReads() {
        var settings = WindowServerSettings()
        #expect(settings.take(.bool(false), namespace: "org.pureswift.cacao", key: "effects") == .effects)
        #expect(settings.take(.string("Adwaita"), namespace: "org.gnome.desktop.interface", key: "cursor-theme") == .cursor)
        #expect(settings.take(.int32(48), namespace: "org.gnome.desktop.interface", key: "cursor-size") == .cursor)
        #expect(settings.take(.stringPairs([.init("xkb", "de"), .init("ibus", "anthy")]), namespace: "org.gnome.desktop.input-sources", key: "sources") == .keymap)
        #expect(settings.take(.strings(["caps:escape"]), namespace: "org.gnome.desktop.input-sources", key: "xkb-options") == .keymap)
        #expect(settings.take(.uint32(250), namespace: "org.gnome.desktop.peripherals.keyboard", key: "delay") == .keyRepeat)
        #expect(settings.effects == false)
        #expect(settings.cursorTheme == "Adwaita")
        #expect(settings.cursorSize == 48)
        #expect(settings.keymapNames == KeymapNames(layout: "de", variant: "", options: "caps:escape"))
        #expect(settings.keyRepeat == KeyRepeat(rate: 25, delay: 250))
    }

    @Test func locksAfterTheIdleDelayUnlessLockingIsOff() {
        var settings = WindowServerSettings()
        // Unread, the settings' defaults: five minutes.
        #expect(settings.lockDelay == 300)
        #expect(settings.screenOffDelay == 300)
        #expect(settings.locksWithScreenOff)
        #expect(settings.take(.uint32(60), namespace: "org.gnome.desktop.session", key: "idle-delay") == .idle)
        #expect(settings.lockDelay == 60)
        #expect(settings.take(.bool(false), namespace: "org.gnome.desktop.screensaver", key: "lock-enabled") == .idle)
        #expect(settings.lockDelay == 0)
        // The screens still turn off.
        #expect(settings.screenOffDelay == 60)
        #expect(!settings.locksWithScreenOff)
        // Never idle is never locked.
        #expect(settings.take(.bool(true), namespace: "org.gnome.desktop.screensaver", key: "lock-enabled") == .idle)
        #expect(settings.take(.uint32(0), namespace: "org.gnome.desktop.session", key: "idle-delay") == .idle)
        #expect(settings.lockDelay == 0)
        #expect(settings.screenOffDelay == 0)
    }

    @Test func leavesOtherKeysAndTypes() {
        var settings = WindowServerSettings()
        #expect(settings.take(.string("prefer-dark"), namespace: "org.gnome.desktop.interface", key: "color-scheme") == nil)
        #expect(settings.take(.string("48"), namespace: "org.gnome.desktop.interface", key: "cursor-size") == nil)
        #expect(settings.take(.strings(["us"]), namespace: "org.gnome.desktop.input-sources", key: "sources") == nil)
        #expect(settings == WindowServerSettings())
        // Unread, the keyboard is the session's and repeats as the server starts.
        #expect(settings.keymapNames == KeymapNames())
        #expect(settings.keyRepeat == KeyRepeat(rate: 25, delay: 600))
    }

    @Test func readsEveryKeyTheSettingsServe() {
        let served = AppearanceSettings().portalValues
        var settings = WindowServerSettings()
        var parts = Set<WindowServerSettings.Part>()
        for (namespace, key) in WindowServerSettings.keys {
            guard let value = served[namespace]?[key] else {
                Issue.record("The settings don't serve \(namespace) \(key)")
                continue
            }
            if let part = settings.take(value, namespace: namespace, key: key) {
                parts.insert(part)
            } else {
                Issue.record("\(namespace) \(key) isn't taken as \(value)")
            }
        }
        #expect(parts == Set(WindowServerSettings.Part.allCases))
    }
}

@Suite struct KeyboardLayoutSelectionTests {

    private let layouts = [KeyboardLayout(layout: "us"), KeyboardLayout(layout: "de", variant: "nodeadkeys"), KeyboardLayout(layout: "fr")]

    @Test func nextGoesAround() {
        var selection = KeyboardLayoutSelection(layouts: layouts)
        #expect(selection.current == layouts[0])
        #expect(selection.next == 1)
        selection.index = 2
        #expect(selection.next == 0)
        // No other to go to.
        #expect(KeyboardLayoutSelection(layouts: [layouts[0]]).next == nil)
        #expect(KeyboardLayoutSelection().next == nil)
        #expect(KeyboardLayoutSelection().current == nil)
        #expect(!KeyboardLayoutSelection(layouts: [layouts[0]]).hasChoice)
        // A number past the layouts is the first.
        #expect(KeyboardLayoutSelection(layouts: layouts, index: 7).index == 0)
    }

    @Test func crossesTheBus() {
        let selection = KeyboardLayoutSelection(layouts: layouts, index: 1)
        #expect(KeyboardLayoutSelection(arguments: selection.arguments) == selection)
        #expect(KeyboardLayoutSelection(arguments: KeyboardLayoutSelection().arguments) == KeyboardLayoutSelection())
        #expect(selection.arguments.map { String($0.type) } == ["as", "u"])
        #expect(KeyboardLayoutSelection(arguments: [.string("us"), .uint32(0)]) == nil)
        #expect(KeyboardLayoutSelection(arguments: []) == nil)
    }

    @Test func titles() {
        #expect(layouts[0].shortTitle == "US")
        #expect(layouts[1].shortTitle == "DE")
        #expect(layouts[1].title == "DE (nodeadkeys)")
        #expect(layouts[2].title == "FR")
    }

    @Test func noMoreLayoutsThanAKeymapHas() {
        let many = ["us", "de", "bad,name", "fr", "es", "it"].map { KeyboardLayout(layout: $0) }
        #expect(KeyboardLayout.usable(many).map(\.layout) == ["us", "de", "fr", "es"])
        #expect(KeymapNames(layouts: many, options: []).layout == "us,de,fr,es")
        var settings = WindowServerSettings()
        _ = settings.take(.stringPairs(many.map { .init("xkb", $0.sourceID) }), namespace: "org.gnome.desktop.input-sources", key: "sources")
        #expect(settings.usableKeyboardLayouts.map(\.layout) == ["us", "de", "fr", "es"])
    }
}
