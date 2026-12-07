//
//  KeyboardLayoutSelection.swift
//  CacaoShellKit
//

import DBus

/// The keyboard's layouts and the one being typed in, as the window server
/// tells the menu bar.
///
/// The window server serves it on `org.pureswift.Cacao.WindowServer1`:
/// the `GetKeyboardLayouts` method returns it, and the
/// `KeyboardLayoutsChanged` signal carries it each time the layouts or the
/// choice change. Both use the arguments `asu`: each layout by GNOME's name
/// for it as an input source, such as `de+nodeadkeys`, and the number of
/// the one typed in. `SelectKeyboardLayout` takes a number, `u`, and types
/// in that one. While the layout is the session's, there are no layouts.
public struct KeyboardLayoutSelection: Equatable, Sendable {

    /// The layouts the settings name, in their order.
    public var layouts: [KeyboardLayout]

    /// Which of them is typed in.
    public var index: Int

    public init(layouts: [KeyboardLayout] = [], index: Int = 0) {
        self.layouts = layouts
        self.index = layouts.indices.contains(index) ? index : 0
    }

    /// The layout typed in, or `nil` while it's the session's.
    public var current: KeyboardLayout? {
        layouts.indices.contains(index) ? layouts[index] : nil
    }

    /// Whether there's a choice to make.
    public var hasChoice: Bool {
        layouts.count > 1
    }

    /// The number of the layout after the one typed in, around to the
    /// first, or `nil` when there's no other.
    public var next: Int? {
        hasChoice ? (index + 1) % layouts.count : nil
    }
}

public extension KeyboardLayout {

    /// A few letters for the layout in the menu bar, such as `DE`.
    var shortTitle: String {
        layout.uppercased()
    }

    /// The layout's name in a menu, such as `DE (nodeadkeys)`.
    var title: String {
        variant.isEmpty ? shortTitle : "\(shortTitle) (\(variant))"
    }
}

public extension KeyboardLayoutSelection {

    static let getKeyboardLayouts = DBusMember(rawValue: "GetKeyboardLayouts")!

    static let selectKeyboardLayout = DBusMember(rawValue: "SelectKeyboardLayout")!

    static let keyboardLayoutsChanged = DBusMember(rawValue: "KeyboardLayoutsChanged")!

    /// The signature of the method's reply and of the signal.
    static let signature = DBusSignature(rawValue: "asu")!

    /// The names of the arguments, for introspection.
    static let argumentNames = ["layouts", "current"]

    /// The signal's identity, for emitting it.
    static let keyboardLayoutsChangedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: keyboardLayoutsChanged
    )

    /// The method's reply and the signal's arguments.
    var arguments: [DBusMessageArgument] {
        [
            PortalValue.strings(layouts.map(\.sourceID)).messageArgument,
            .uint32(UInt32(index)),
        ]
    }

    /// Reads the arguments of the method's reply or of the signal, or
    /// `nil` when they aren't the interface's.
    init?(arguments: [DBusMessageArgument]) {
        guard arguments.count == 2,
              case let .strings(names)? = PortalValue(arguments[0]),
              case let .uint32(index) = arguments[1]
        else { return nil }
        self.init(layouts: names.compactMap(KeyboardLayout.init(sourceID:)), index: Int(index))
    }
}
