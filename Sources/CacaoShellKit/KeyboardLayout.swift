//
//  KeyboardLayout.swift
//  CacaoShellKit
//

/// A keyboard layout: an XKB layout and, for some, a variant of it, such as
/// `de` and `nodeadkeys`.
public struct KeyboardLayout: Codable, Equatable, Hashable, Sendable {

    public var layout: String

    /// The variant, or an empty string for the layout as it is.
    public var variant: String

    public init(layout: String, variant: String = "") {
        self.layout = layout
        self.variant = variant
    }

    /// Reads GNOME's name for an XKB input source: `de`, or
    /// `de+nodeadkeys`.
    public init?(sourceID: String) {
        let parts = sourceID.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(layout: String(parts[0]), variant: parts.count > 1 ? String(parts[1]) : "")
        guard isValid else { return nil }
    }

    /// GNOME's name for the layout as an input source.
    public var sourceID: String {
        variant.isEmpty ? layout : layout + "+" + variant
    }

    /// Whether the names are ones XKB could have. Layouts are given to XKB
    /// in lists, so a name with a comma would be read as two.
    public var isValid: Bool {
        !layout.isEmpty && Self.isName(layout) && Self.isName(variant)
    }

    /// The XKB layouts among GNOME's input sources, each a kind and a
    /// name. Sources of other kinds, such as input methods, are left out.
    public static func layouts(sources: [PortalValue.StringPair]) -> [KeyboardLayout] {
        sources.compactMap { $0.first == "xkb" ? KeyboardLayout(sourceID: $0.second) : nil }
    }

    /// The layouts of a list a keymap can have: those with names XKB could
    /// have, and no more than its four.
    public static func usable(_ layouts: [KeyboardLayout]) -> [KeyboardLayout] {
        Array(layouts.filter(\.isValid).prefix(4))
    }

    /// Whether a string has only what XKB's names are made of.
    static func isName(_ name: String) -> Bool {
        name.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "_"), UInt8(ascii: "-"), UInt8(ascii: "("), UInt8(ascii: ")"):
                true
            default:
                false
            }
        }
    }
}

/// The names XKB makes a keymap from: lists with commas between. A name
/// that's `nil` is the session's, from `XKB_DEFAULT_LAYOUT` and the like,
/// or the system's default.
public struct KeymapNames: Equatable, Hashable, Sendable {

    /// The layouts, such as `us,de`.
    public var layout: String?

    /// Each layout's variant, such as `,nodeadkeys`.
    public var variant: String?

    /// The options, such as `compose:ralt,caps:escape`.
    public var options: String?

    public init(layout: String? = nil, variant: String? = nil, options: String? = nil) {
        self.layout = layout
        self.variant = variant
        self.options = options
    }

    /// The names for the settings' layouts and options. Without layouts
    /// the session's are kept, and without options the session's are.
    /// Layouts and options XKB couldn't have are left out, and layouts
    /// past XKB's four.
    public init(layouts: [KeyboardLayout], options: [String]) {
        let layouts = KeyboardLayout.usable(layouts)
        if !layouts.isEmpty {
            layout = layouts.map(\.layout).joined(separator: ",")
            variant = layouts.map(\.variant).joined(separator: ",")
        }
        let options = options.filter(Self.isOption)
        if !options.isEmpty {
            self.options = options.joined(separator: ",")
        }
    }

    /// Whether a string could be an XKB option, such as `grp:alt_shift_toggle`.
    public static func isOption(_ option: String) -> Bool {
        !option.isEmpty && option.split(separator: ":", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && KeyboardLayout.isName(String(part))
        }
    }
}

/// How held keys repeat.
public struct KeyRepeat: Equatable, Hashable, Sendable {

    /// Keys a second, or 0 for none.
    public var rate: Int32

    /// Milliseconds a key is held before it repeats.
    public var delay: Int32

    public init(rate: Int32, delay: Int32) {
        self.rate = rate
        self.delay = delay
    }

    /// From the settings: whether keys repeat, and the milliseconds before
    /// the first repeat and between repeats.
    public init(repeats: Bool, delay: UInt32, interval: UInt32) {
        let interval = min(max(interval, 1), 2000)
        let rate = max(1, Int32((1000 / Double(interval)).rounded()))
        self.init(rate: repeats ? rate : 0, delay: Int32(min(max(delay, 100), 5000)))
    }
}
