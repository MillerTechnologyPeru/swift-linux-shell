//
//  WindowServerSettings.swift
//  CacaoShellKit
//

/// The settings the window server acts on itself, as it has read them from
/// the settings portal: the desktop's effects, the cursor theme, the
/// keyboard's layouts and key repeat, how pointing devices work, the
/// shortcuts, when the screen locks, what happens when the computer is left
/// unused, how windows and spaces work, and Night Light. A value it hasn't
/// read is `nil`, or for pointing devices, shortcuts and the options the
/// settings' default.
public struct WindowServerSettings: Equatable, Sendable {

    public var effects: Bool?

    public var cursorTheme: String?

    public var cursorSize: Int32?

    public var keyboardLayouts: [KeyboardLayout]?

    public var keyboardOptions: [String]?

    public var keyboardLayoutPerWindow: Bool?

    public var keyRepeats: Bool?

    public var keyRepeatDelay: UInt32?

    public var keyRepeatInterval: UInt32?

    public var pointers = PointerSettings()

    public var shortcuts = KeyboardShortcuts()

    public var idleDelay: UInt32?

    public var locksWhenIdle: Bool?

    /// The options it reads: see `optionNamespaces`.
    public var options = DesktopOptions()

    public init() { }

    /// What a setting changes in the window server.
    public enum Part: CaseIterable, Hashable, Sendable {
        case effects
        case cursor
        case keymap
        case layoutPerWindow
        case keyRepeat
        case pointers
        case shortcuts
        case idle
        case options
    }

    /// The namespaces of the options the window server acts on.
    private static let optionNamespaces: Set = [
        NightLight.namespace, PowerOptions.namespace, "org.gnome.mutter", "org.gnome.desktop.wm.preferences",
        "org.gnome.shell.app-switcher", DockLayout.namespace, "org.pureswift.cacao.effects",
    ]

    /// One of the interface's, whose others are read for themselves.
    private static let hotCornerKey = "enable-hot-corners"

    private static let interface = "org.gnome.desktop.interface"
    private static let inputSources = "org.gnome.desktop.input-sources"
    private static let keyboard = "org.gnome.desktop.peripherals.keyboard"
    private static let session = "org.gnome.desktop.session"
    private static let screensaver = "org.gnome.desktop.screensaver"

    /// The portal's keys the window server reads.
    public static let keys: [(namespace: String, key: String)] = [
        (AppearanceSettings.cacaoNamespace, "effects"),
        (interface, "cursor-theme"),
        (interface, "cursor-size"),
        (inputSources, "sources"),
        (inputSources, "xkb-options"),
        (inputSources, "per-window"),
        (keyboard, "repeat"),
        (keyboard, "delay"),
        (keyboard, "repeat-interval"),
        (session, "idle-delay"),
        (screensaver, "lock-enabled"),
    ] + pointerKeys + KeyboardShortcuts().portalValues.keys.sorted().map { (KeyboardShortcuts.namespace, $0) }
        + optionKeys

    private static let optionKeys = DesktopOptions.all
        .filter { optionNamespaces.contains($0.namespace) || ($0.namespace == interface && $0.key == hotCornerKey) }
        .map { (namespace: $0.namespace, key: $0.key) }

    private static let pointerKeys = PointerSettings().portalValues
        .sorted { $0.key < $1.key }
        .flatMap { namespace, values in values.keys.sorted().map { (namespace: namespace, key: $0) } }

    /// Takes a key's value, and returns what it changes. A key the window
    /// server doesn't read, or a value of another type, changes nothing.
    public mutating func take(_ value: PortalValue, namespace: String, key: String) -> Part? {
        switch (namespace, key, value) {
        case (AppearanceSettings.cacaoNamespace, "effects", let .bool(on)):
            effects = on
            return .effects
        case (Self.interface, "cursor-theme", let .string(name)):
            cursorTheme = name
            return .cursor
        case (Self.interface, "cursor-size", let .int32(size)):
            cursorSize = size
            return .cursor
        case (Self.inputSources, "sources", let .stringPairs(sources)):
            keyboardLayouts = KeyboardLayout.layouts(sources: sources)
            return .keymap
        case (Self.inputSources, "xkb-options", let .strings(options)):
            keyboardOptions = options
            return .keymap
        case (Self.inputSources, "per-window", let .bool(on)):
            keyboardLayoutPerWindow = on
            return .layoutPerWindow
        case (Self.keyboard, "repeat", let .bool(on)):
            keyRepeats = on
            return .keyRepeat
        case (Self.keyboard, "delay", let .uint32(milliseconds)):
            keyRepeatDelay = milliseconds
            return .keyRepeat
        case (Self.keyboard, "repeat-interval", let .uint32(milliseconds)):
            keyRepeatInterval = milliseconds
            return .keyRepeat
        case (Self.session, "idle-delay", let .uint32(seconds)):
            idleDelay = seconds
            return .idle
        case (Self.screensaver, "lock-enabled", let .bool(on)):
            locksWhenIdle = on
            return .idle
        default:
            if pointers.take(value, namespace: namespace, key: key) {
                return .pointers
            }
            if Self.optionNamespaces.contains(namespace) || (namespace == Self.interface && key == Self.hotCornerKey) {
                return options.take(value, namespace: namespace, key: key) ? .options : nil
            }
            return shortcuts.take(value, namespace: namespace, key: key) ? .shortcuts : nil
        }
    }

    /// The layouts the keymap has, in its order.
    public var usableKeyboardLayouts: [KeyboardLayout] {
        KeyboardLayout.usable(keyboardLayouts ?? [])
    }

    /// The names to make the keyboards' keymap from.
    public var keymapNames: KeymapNames {
        KeymapNames(layouts: keyboardLayouts ?? [], options: keyboardOptions ?? [])
    }

    /// Seconds without input until the screens turn off, with the
    /// settings' default until it's read; 0 for never.
    public var screenOffDelay: UInt32 {
        idleDelay ?? AppearanceSettings().idleDelay
    }

    /// Whether the screen locks when the screens turn off, with the
    /// settings' default until it's read.
    public var locksWithScreenOff: Bool {
        locksWhenIdle ?? AppearanceSettings().locksWhenIdle
    }

    /// Seconds without input until the screen locks; 0 for never.
    public var lockDelay: UInt32 {
        locksWithScreenOff ? screenOffDelay : 0
    }

    /// How held keys repeat, with the settings' defaults for what hasn't
    /// been read.
    public var keyRepeat: KeyRepeat {
        let defaults = AppearanceSettings()
        return KeyRepeat(
            repeats: keyRepeats ?? defaults.keyRepeat,
            delay: keyRepeatDelay ?? defaults.keyRepeatDelay,
            interval: keyRepeatInterval ?? defaults.keyRepeatInterval
        )
    }
}
