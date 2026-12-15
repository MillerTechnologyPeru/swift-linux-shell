//
//  AppearanceSettings.swift
//  CacaoShellKit
//

/// The appearance state the settings service holds and serves through the
/// portal: one source of truth for Cacao apps, Perry's Mac apps and Flatpak
/// GNOME apps.
public struct AppearanceSettings: Codable, Equatable, Hashable, Sendable {

    public var colorScheme: ColorScheme

    public var accentColor: AccentColor

    public var contrast: Contrast

    /// Window buttons, in GNOME's `button-layout` syntax. The close,
    /// minimize and maximize buttons are on the left by default.
    public var buttonLayout: String

    public var fontName: String

    public var monospaceFontName: String

    public var iconTheme: String

    public var cursorTheme: String

    public var cursorSize: Int32

    /// The form factor of each screen, by output name. Screens not listed
    /// use the device's default.
    public var formFactors: [String: FormFactor]

    /// Whether the desktop draws its effects: window shadows and
    /// animations. Off by default on PowerPC, whose GPUs are too slow.
    public var effects: Bool

    /// The keyboard's layouts, the first being the one typed in. With none,
    /// the layout is the session's: `XKB_DEFAULT_LAYOUT`, or the system's.
    public var keyboardLayouts: [KeyboardLayout]

    /// XKB options, such as `compose:ralt`. With none, the session's.
    public var keyboardOptions: [String]

    /// Whether each window has its own layout, or all have the same.
    public var keyboardLayoutPerWindow: Bool

    /// Whether a held key repeats.
    public var keyRepeat: Bool

    /// Milliseconds a key is held before it repeats.
    public var keyRepeatDelay: UInt32

    /// Milliseconds between a held key's repeats.
    public var keyRepeatInterval: UInt32

    /// How mice, touchpads and pointing sticks work.
    public var pointers: PointerSettings

    /// The session's keyboard shortcuts.
    public var shortcuts: KeyboardShortcuts

    /// Everything else, each with a name, a type and a default.
    public var options: DesktopOptions

    /// Seconds without a key pressed or the pointer moved until the
    /// session is idle; 0 for never.
    public var idleDelay: UInt32

    /// Whether the screen locks when the session is idle.
    public var locksWhenIdle: Bool

    /// Effects' default for this machine.
    public static var defaultEffects: Bool {
        #if arch(powerpc) || arch(powerpc64)
        false
        #else
        true
        #endif
    }

    public init(
        colorScheme: ColorScheme = .noPreference,
        accentColor: AccentColor = .blue,
        contrast: Contrast = .normal,
        buttonLayout: String = "close,minimize,maximize:",
        fontName: String = "Inter 10",
        monospaceFontName: String = "JetBrains Mono 10",
        iconTheme: String = "elementary",
        cursorTheme: String = "Cacao",
        cursorSize: Int32 = 24,
        formFactors: [String: FormFactor] = [:],
        effects: Bool = AppearanceSettings.defaultEffects,
        keyboardLayouts: [KeyboardLayout] = [],
        keyboardOptions: [String] = [],
        keyboardLayoutPerWindow: Bool = false,
        keyRepeat: Bool = true,
        keyRepeatDelay: UInt32 = 600,
        keyRepeatInterval: UInt32 = 40,
        pointers: PointerSettings = PointerSettings(),
        shortcuts: KeyboardShortcuts = KeyboardShortcuts(),
        options: DesktopOptions = DesktopOptions(),
        idleDelay: UInt32 = 300,
        locksWhenIdle: Bool = true
    ) {
        self.colorScheme = colorScheme
        self.accentColor = accentColor
        self.contrast = contrast
        self.buttonLayout = buttonLayout
        self.fontName = fontName
        self.monospaceFontName = monospaceFontName
        self.iconTheme = iconTheme
        self.cursorTheme = cursorTheme
        self.cursorSize = cursorSize
        self.formFactors = formFactors
        self.effects = effects
        self.keyboardLayouts = keyboardLayouts
        self.keyboardOptions = keyboardOptions
        self.keyboardLayoutPerWindow = keyboardLayoutPerWindow
        self.keyRepeat = keyRepeat
        self.keyRepeatDelay = keyRepeatDelay
        self.keyRepeatInterval = keyRepeatInterval
        self.pointers = pointers
        self.shortcuts = shortcuts
        self.options = options
        self.idleDelay = idleDelay
        self.locksWhenIdle = locksWhenIdle
    }

    /// Reads saved settings. A key the file doesn't have, as when it was
    /// saved before the key existed, takes its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppearanceSettings()
        colorScheme = try container.decodeIfPresent(ColorScheme.self, forKey: .colorScheme) ?? defaults.colorScheme
        accentColor = try container.decodeIfPresent(AccentColor.self, forKey: .accentColor) ?? defaults.accentColor
        contrast = try container.decodeIfPresent(Contrast.self, forKey: .contrast) ?? defaults.contrast
        buttonLayout = try container.decodeIfPresent(String.self, forKey: .buttonLayout) ?? defaults.buttonLayout
        fontName = try container.decodeIfPresent(String.self, forKey: .fontName) ?? defaults.fontName
        monospaceFontName = try container.decodeIfPresent(String.self, forKey: .monospaceFontName) ?? defaults.monospaceFontName
        iconTheme = try container.decodeIfPresent(String.self, forKey: .iconTheme) ?? defaults.iconTheme
        cursorTheme = try container.decodeIfPresent(String.self, forKey: .cursorTheme) ?? defaults.cursorTheme
        cursorSize = try container.decodeIfPresent(Int32.self, forKey: .cursorSize) ?? defaults.cursorSize
        formFactors = try container.decodeIfPresent([String: FormFactor].self, forKey: .formFactors) ?? defaults.formFactors
        effects = try container.decodeIfPresent(Bool.self, forKey: .effects) ?? defaults.effects
        keyboardLayouts = try container.decodeIfPresent([KeyboardLayout].self, forKey: .keyboardLayouts) ?? defaults.keyboardLayouts
        keyboardOptions = try container.decodeIfPresent([String].self, forKey: .keyboardOptions) ?? defaults.keyboardOptions
        keyboardLayoutPerWindow = try container.decodeIfPresent(Bool.self, forKey: .keyboardLayoutPerWindow) ?? defaults.keyboardLayoutPerWindow
        keyRepeat = try container.decodeIfPresent(Bool.self, forKey: .keyRepeat) ?? defaults.keyRepeat
        keyRepeatDelay = try container.decodeIfPresent(UInt32.self, forKey: .keyRepeatDelay) ?? defaults.keyRepeatDelay
        keyRepeatInterval = try container.decodeIfPresent(UInt32.self, forKey: .keyRepeatInterval) ?? defaults.keyRepeatInterval
        pointers = try container.decodeIfPresent(PointerSettings.self, forKey: .pointers) ?? defaults.pointers
        shortcuts = try container.decodeIfPresent(KeyboardShortcuts.self, forKey: .shortcuts) ?? defaults.shortcuts
        options = try container.decodeIfPresent(DesktopOptions.self, forKey: .options) ?? defaults.options
        idleDelay = try container.decodeIfPresent(UInt32.self, forKey: .idleDelay) ?? defaults.idleDelay
        locksWhenIdle = try container.decodeIfPresent(Bool.self, forKey: .locksWhenIdle) ?? defaults.locksWhenIdle
    }
}

public extension AppearanceSettings {

    /// The portal's `color-scheme` values.
    enum ColorScheme: UInt32, Codable, CaseIterable, Sendable {
        case noPreference = 0
        case dark = 1
        case light = 2
    }

    /// The portal's `contrast` values.
    enum Contrast: UInt32, Codable, CaseIterable, Sendable {
        case normal = 0
        case high = 1
    }

    /// The portal's `accent-color`: sRGB components from 0 to 1.
    struct AccentColor: Codable, Equatable, Hashable, Sendable {

        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        public static let blue = AccentColor(red: 0.21, green: 0.52, blue: 0.89)
    }
}

// MARK: - Portal keys

public extension AppearanceSettings {

    /// The namespace of the desktop's own settings in the portal.
    static let cacaoNamespace = "org.pureswift.cacao"

    /// The namespaces and keys the portal serves, each with its value.
    ///
    /// `org.freedesktop.appearance` is the standard namespace. The
    /// `org.gnome.*` ones answer the reads GTK makes through the portal in a
    /// Flatpak, so no GSettings store is needed. The keyboard's and the
    /// pointing devices' are GNOME's too, which the window server follows.
    var portalValues: [String: [String: PortalValue]] {
        let values: [String: [String: PortalValue]] = [
            "org.freedesktop.appearance": [
                "color-scheme": .uint32(colorScheme.rawValue),
                "accent-color": .color(accentColor.red, accentColor.green, accentColor.blue),
                "contrast": .uint32(contrast.rawValue),
            ],
            "org.gnome.desktop.interface": [
                "color-scheme": .string(gnomeColorScheme),
                "font-name": .string(fontName),
                "monospace-font-name": .string(monospaceFontName),
                "icon-theme": .string(iconTheme),
                "cursor-theme": .string(cursorTheme),
                "cursor-size": .int32(cursorSize),
                // GTK's animations follow the desktop's effects.
                "enable-animations": .bool(effects),
            ],
            "org.gnome.desktop.wm.preferences": [
                "button-layout": .string(buttonLayout),
            ],
            "org.gnome.desktop.input-sources": [
                "sources": .stringPairs(keyboardLayouts.map { .init("xkb", $0.sourceID) }),
                "xkb-options": .strings(keyboardOptions),
                "per-window": .bool(keyboardLayoutPerWindow),
            ],
            "org.gnome.desktop.peripherals.keyboard": [
                "repeat": .bool(keyRepeat),
                "delay": .uint32(keyRepeatDelay),
                "repeat-interval": .uint32(keyRepeatInterval),
            ],
            "org.gnome.desktop.session": [
                "idle-delay": .uint32(idleDelay),
            ],
            "org.gnome.desktop.screensaver": [
                "lock-enabled": .bool(locksWhenIdle),
            ],
            // The desktop's own: effects, which the window server follows.
            Self.cacaoNamespace: [
                "effects": .bool(effects),
            ],
            KeyboardShortcuts.namespace: shortcuts.portalValues,
        ]
        return values
            .merging(pointers.portalValues) { value, _ in value }
            .merging(options.portalValues) { $0.merging($1) { value, _ in value } }
    }

    /// GNOME's own name for the color scheme.
    private var gnomeColorScheme: String {
        switch colorScheme {
        case .noPreference: return "default"
        case .dark: return "prefer-dark"
        case .light: return "prefer-light"
        }
    }

    /// The value for one key, or nil if the portal doesn't serve it.
    func portalValue(namespace: String, key: String) -> PortalValue? {
        portalValues[namespace]?[key]
    }

    /// The namespaces matching a ReadAll pattern list. An empty list, or an
    /// empty pattern, matches everything; a trailing `*` matches a prefix.
    func portalValues(matching patterns: [String]) -> [String: [String: PortalValue]] {
        let all = portalValues
        let patterns = patterns.filter { !$0.isEmpty }
        guard !patterns.isEmpty else {
            return all
        }
        return all.filter { namespace, _ in
            patterns.contains { pattern in
                if pattern.hasSuffix("*") {
                    return namespace.hasPrefix(pattern.dropLast())
                }
                return namespace == pattern
            }
        }
    }

    /// The keys whose values differ from another settings value, as
    /// `(namespace, key, new value)`, for `SettingChanged`.
    func changes(from old: AppearanceSettings) -> [(namespace: String, key: String, value: PortalValue)] {
        let oldValues = old.portalValues
        var changes = [(namespace: String, key: String, value: PortalValue)]()
        for (namespace, values) in portalValues.sorted(by: { $0.key < $1.key }) {
            for (key, value) in values.sorted(by: { $0.key < $1.key }) where oldValues[namespace]?[key] != value {
                changes.append((namespace, key, value))
            }
        }
        return changes
    }
}

/// A setting's value as the portal sends it.
public enum PortalValue: Equatable, Hashable, Sendable {
    case uint32(UInt32)
    case int32(Int32)
    case string(String)
    case bool(Bool)
    case double(Double)
    /// An accent color: `(ddd)`.
    case color(Double, Double, Double)
    /// A list of strings: `as`.
    case strings([String])
    /// A list of pairs of strings, as GNOME's input sources are: `a(ss)`.
    case stringPairs([StringPair])
    /// A list of three strings each, as the user's own shortcuts are:
    /// `a(sss)`.
    case stringTriples([StringTriple])

    public struct StringPair: Equatable, Hashable, Sendable {

        public var first: String
        public var second: String

        public init(_ first: String, _ second: String) {
            self.first = first
            self.second = second
        }
    }

    public struct StringTriple: Equatable, Hashable, Sendable {

        public var first: String
        public var second: String
        public var third: String

        public init(_ first: String, _ second: String, _ third: String) {
            self.first = first
            self.second = second
            self.third = third
        }
    }
}
