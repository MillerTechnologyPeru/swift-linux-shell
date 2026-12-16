//
//  KeyboardShortcuts.swift
//  CacaoShellKit
//

import DBus

/// The session's keyboard shortcuts: the keys for each of the desktop's
/// actions, and the user's own, which run a command.
///
/// Keys are written as GTK and GNOME write them, `<Super><Shift>q`: the
/// modifiers, and XKB's name for the key. Only what was changed is kept, so
/// a default that changes later reaches everyone who left it alone.
public struct KeyboardShortcuts: Codable, Equatable, Hashable, Sendable {

    /// What a shortcut does.
    public enum Action: String, Codable, CaseIterable, Sendable {

        case showApps = "show-apps"
        case showWindows = "show-windows"
        case showAppWindows = "show-app-windows"
        case showDesktop = "show-desktop"
        case previousSpace = "previous-space"
        case nextSpace = "next-space"
        case moveToPreviousSpace = "move-to-previous-space"
        case moveToNextSpace = "move-to-next-space"
        case nextKeyboardLayout = "next-keyboard-layout"
        case lockScreen = "lock-screen"
        case logOut = "log-out"
        case logOutNow = "log-out-now"
        case forceQuit = "force-quit"
        /// The screenshot tools: the toolbar to choose from, and a picture
        /// of the screen or of an area, or of a window from the area's
        /// Space, saved or copied.
        case screenshot
        case screenshotScreen = "screenshot-screen"
        case screenshotScreenToClipboard = "screenshot-screen-to-clipboard"
        case screenshotArea = "screenshot-area"
        case screenshotAreaToClipboard = "screenshot-area-to-clipboard"

        /// The keys it has unless others are chosen: the Mac's, with Super
        /// as Command.
        public var defaultKeys: [String] {
            switch self {
            case .showApps: ["<Super>space"]
            case .showWindows: ["<Control>Up"]
            case .showAppWindows: ["<Control>Down"]
            case .showDesktop: ["<Super>F3"]
            case .previousSpace: ["<Control>Left"]
            case .nextSpace: ["<Control>Right"]
            case .moveToPreviousSpace: ["<Control><Shift>Left"]
            case .moveToNextSpace: ["<Control><Shift>Right"]
            case .nextKeyboardLayout: ["<Control>space"]
            case .lockScreen: ["<Control><Super>q"]
            case .logOut: ["<Shift><Super>q"]
            case .logOutNow: ["<Alt><Shift><Super>q"]
            case .forceQuit: ["<Alt><Super>Escape"]
            case .screenshot: ["<Shift><Super>5", "Print"]
            case .screenshotScreen: ["<Shift><Super>3"]
            case .screenshotScreenToClipboard: ["<Control><Shift><Super>3"]
            case .screenshotArea: ["<Shift><Super>4"]
            case .screenshotAreaToClipboard: ["<Control><Shift><Super>4"]
            }
        }
    }

    /// One of the user's own.
    public struct Custom: Codable, Equatable, Hashable, Sendable {

        public var name: String

        /// Run by the shell, `/bin/sh`.
        public var command: String

        public var keys: String

        public init(name: String, command: String, keys: String) {
            self.name = name
            self.command = command
            self.keys = keys
        }
    }

    /// The actions whose keys were chosen. None is a shortcut turned off.
    private var chosen: [String: [String]]

    public var custom: [Custom]

    public init(custom: [Custom] = []) {
        chosen = [:]
        self.custom = custom
    }

    /// An action's keys: those chosen, or its default.
    public subscript(action: Action) -> [String] {
        get {
            chosen[action.rawValue] ?? action.defaultKeys
        }
        set {
            chosen[action.rawValue] = newValue == action.defaultKeys ? nil : newValue
        }
    }
}

// MARK: - Portal keys

public extension KeyboardShortcuts {

    static let namespace = "org.pureswift.cacao.shortcuts"

    /// The key the user's own are under, beside one for each action.
    static let customKey = "custom"

    /// What `Set` takes in place of keys to go back to an action's own.
    static let defaultKeys = ["default"]

    /// Each action's keys, `as`, and the user's own, `a(sss)`: a name, a
    /// command and its keys.
    var portalValues: [String: PortalValue] {
        var values: [String: PortalValue] = [
            Self.customKey: .stringTriples(custom.map { .init($0.name, $0.command, $0.keys) })
        ]
        for action in Action.allCases {
            values[action.rawValue] = .strings(self[action])
        }
        return values
    }

    /// Takes a key's value. Returns false, and changes nothing, for a key
    /// that isn't here or a value of another type.
    @discardableResult
    mutating func take(_ value: PortalValue, namespace: String, key: String) -> Bool {
        guard namespace == Self.namespace else { return false }
        switch value {
        case let .stringTriples(list) where key == Self.customKey:
            custom = list.map { Custom(name: $0.first, command: $0.second, keys: $0.third) }
            return true
        case let .strings(keys):
            guard let action = Action(rawValue: key) else { return false }
            self[action] = keys == Self.defaultKeys ? action.defaultKeys : keys.filter { KeyCombination($0) != nil }
            return true
        default:
            return false
        }
    }
}

// MARK: - Recording

public extension KeyboardShortcuts {

    /// The window server's method for Settings to choose keys with,
    /// `RecordShortcut() -> s`: it takes the next keys pressed, whatever
    /// they're for, and answers with them once they could be a shortcut,
    /// or with an empty string when Escape is pressed or none comes.
    static let recordShortcut = DBusMember(rawValue: "RecordShortcut")!
}

/// A key and the modifiers held with it.
public struct KeyCombination: Equatable, Hashable, Sendable {

    public struct Modifiers: OptionSet, Hashable, Sendable {

        public let rawValue: UInt8

        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1)
        public static let alt = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let `super` = Modifiers(rawValue: 8)

        /// The Mac's order.
        fileprivate static let names: [(Modifiers, String)] = [
            (.control, "Control"), (.alt, "Alt"), (.shift, "Shift"), (.super, "Super"),
        ]
    }

    public var modifiers: Modifiers

    /// XKB's name for the key, such as `q` or `Escape`.
    public var key: String

    public init(modifiers: Modifiers, key: String) {
        self.modifiers = modifiers
        self.key = key
    }

    /// Reads `<Super><Shift>q`, or `nil` when it isn't that. GTK's other
    /// names for the modifiers are read too.
    public init?(_ string: String) {
        var modifiers = Modifiers()
        var rest = Substring(string)
        while rest.first == "<" {
            guard let end = rest.firstIndex(of: ">") else { return nil }
            switch rest[rest.index(after: rest.startIndex)..<end].lowercased() {
            case "control", "ctrl", "primary": modifiers.insert(.control)
            case "alt", "mod1": modifiers.insert(.alt)
            case "shift": modifiers.insert(.shift)
            case "super", "mod4": modifiers.insert(.super)
            default: return nil
            }
            rest = rest[rest.index(after: end)...]
        }
        guard !rest.isEmpty, rest.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        self.init(modifiers: modifiers, key: String(rest))
    }

    /// As it's read.
    public var description: String {
        Modifiers.names.filter { modifiers.contains($0.0) }.map { "<\($0.1)>" }.joined() + key
    }
}
