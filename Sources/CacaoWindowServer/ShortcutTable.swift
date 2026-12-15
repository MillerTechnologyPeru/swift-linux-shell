//
//  ShortcutTable.swift
//  CacaoWindowServer
//

import CacaoShellKit
import CWLRoots

/// What each of the settings' shortcuts does, found by the key pressed.
struct ShortcutTable {

    enum Command {
        case action(KeyboardShortcuts.Action)
        /// The user's own.
        case run(String)
    }

    private struct Key: Hashable {
        var keysym: UInt32
        var modifiers: KeyCombination.Modifiers
    }

    private var commands: [Key: Command] = [:]

    /// The desktop's actions come before the user's own when both have the
    /// same keys. Keys XKB doesn't know are left out.
    init(_ shortcuts: KeyboardShortcuts) {
        for custom in shortcuts.custom {
            add(.run(custom.command), for: custom.keys)
        }
        for action in KeyboardShortcuts.Action.allCases {
            for keys in shortcuts[action] {
                add(.action(action), for: keys)
            }
        }
    }

    private mutating func add(_ command: Command, for keys: String) {
        guard let combination = KeyCombination(keys) else { return }
        // Pressed keys come in lowercase, whatever Shift does to them.
        let keysym = cwl_keysym_from_name(combination.key.count == 1 ? combination.key.lowercased() : combination.key)
        guard keysym != 0 else { return }
        commands[Key(keysym: keysym, modifiers: combination.modifiers)] = command
    }

    func command(for shortcut: Shortcut) -> Command? {
        commands[Key(keysym: shortcut.keysym, modifiers: shortcut.combination)]
    }
}

extension Shortcut {

    /// The modifiers held, of those a shortcut can have.
    var combination: KeyCombination.Modifiers {
        var modifiers = KeyCombination.Modifiers()
        if hasControl { modifiers.insert(.control) }
        if hasAlt { modifiers.insert(.alt) }
        if hasShift { modifiers.insert(.shift) }
        if hasSuper { modifiers.insert(.super) }
        return modifiers
    }

    /// The keys as the settings have them, or `nil` when they can't be a
    /// shortcut: a modifier by itself, or a key that's typed with.
    var keys: KeyCombination? {
        // Shift, Control, Caps Lock, Alt, Super and the like, and the keys
        // that change the layout or the level.
        let isModifier = (0xffe1...0xffee).contains(keysym) || (0xfe01...0xfe13).contains(keysym) || keysym == 0xff7f
        let standsAlone = (0xffbe...0xffe0).contains(keysym) || (0x1008ff00...0x1008ffff).contains(keysym) || keysym == 0xff61
        guard !isModifier, standsAlone || !combination.subtracting(.shift).isEmpty else { return nil }
        var buffer = [CChar](repeating: 0, count: 64)
        cwl_keysym_name(keysym, &buffer, UInt32(buffer.count))
        let name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return name.isEmpty ? nil : KeyCombination(modifiers: combination, key: name)
    }
}
