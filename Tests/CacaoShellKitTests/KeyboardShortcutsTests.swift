//
//  KeyboardShortcutsTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct KeyboardShortcutsTests {

    private let namespace = KeyboardShortcuts.namespace

    @Test func readsKeys() {
        #expect(KeyCombination("<Super><Shift>q") == KeyCombination(modifiers: [.super, .shift], key: "q"))
        #expect(KeyCombination("<Primary><Mod1>F3") == KeyCombination(modifiers: [.control, .alt], key: "F3"))
        #expect(KeyCombination("XF86Tools") == KeyCombination(modifiers: [], key: "XF86Tools"))
        #expect(KeyCombination("<Hyper>q") == nil)
        #expect(KeyCombination("<Super>") == nil)
        #expect(KeyCombination("<Super") == nil)
        #expect(KeyCombination(modifiers: [.super, .shift], key: "q").description == "<Shift><Super>q")
    }

    @Test func defaultsAreWrittenAsTheyAreRead() {
        for action in KeyboardShortcuts.Action.allCases {
            for keys in action.defaultKeys {
                #expect(KeyCombination(keys)?.description == keys)
            }
        }
        // No two actions have the same keys.
        let all = KeyboardShortcuts.Action.allCases.flatMap(\.defaultKeys)
        #expect(Set(all).count == all.count)
    }

    @Test func keepsOnlyWhatChanged() throws {
        var shortcuts = KeyboardShortcuts()
        shortcuts[.showApps] = ["<Super>a"]
        shortcuts[.logOut] = []
        shortcuts[.lockScreen] = KeyboardShortcuts.Action.lockScreen.defaultKeys
        let saved = try JSONEncoder().encode(shortcuts)
        #expect(!String(decoding: saved, as: UTF8.self).contains("lock-screen"))
        let read = try JSONDecoder().decode(KeyboardShortcuts.self, from: saved)
        #expect(read == shortcuts)
        #expect(read[.showApps] == ["<Super>a"])
        #expect(read[.logOut].isEmpty)
        #expect(read[.forceQuit] == ["<Alt><Super>Escape"])
    }

    @Test func crossesThePortal() {
        var shortcuts = KeyboardShortcuts(custom: [.init(name: "Terminal", command: "foot", keys: "<Super>t")])
        shortcuts[.showDesktop] = ["F11"]
        var taken = KeyboardShortcuts()
        for (key, value) in shortcuts.portalValues {
            let isTaken = taken.take(value, namespace: namespace, key: key)
            #expect(isTaken)
            #expect(PortalValue(value.messageArgument) == value)
        }
        #expect(taken == shortcuts)
        // Back to its own, and nothing for keys that can't be.
        taken.take(.strings(["default"]), namespace: namespace, key: "show-desktop")
        #expect(taken[.showDesktop] == ["<Super>F3"])
        taken.take(.strings(["<Nope>x"]), namespace: namespace, key: "show-desktop")
        #expect(taken[.showDesktop].isEmpty)
        let unknown = taken.take(.strings([]), namespace: namespace, key: "fly")
        #expect(!unknown)
    }
}
