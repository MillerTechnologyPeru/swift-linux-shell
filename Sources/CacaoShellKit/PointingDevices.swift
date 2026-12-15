//
//  PointingDevices.swift
//  CacaoShellKit
//

import DBus

/// The kinds of pointing device connected, for Settings to show only what
/// there is to set.
///
/// The window server serves them on `org.pureswift.Cacao.WindowServer1`:
/// the `GetPointingDevices` method returns them, and the
/// `PointingDevicesChanged` signal carries them each time the first of a
/// kind comes or the last goes. Both use the argument `as`.
public enum PointingDevices {

    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case mouse
        case touchpad
        case pointingStick = "pointing-stick"
    }

    public static let getPointingDevices = DBusMember(rawValue: "GetPointingDevices")!

    public static let pointingDevicesChanged = DBusMember(rawValue: "PointingDevicesChanged")!

    /// The signature of the method's reply and of the signal.
    public static let signature = DBusSignature(rawValue: "as")!

    /// The names of the arguments, for introspection.
    public static let argumentNames = ["kinds"]

    /// The signal's identity, for emitting it.
    public static let pointingDevicesChangedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: pointingDevicesChanged
    )

    /// The method's reply and the signal's arguments, always in the same
    /// order.
    public static func arguments(for kinds: Set<Kind>) -> [DBusMessageArgument] {
        [PortalValue.strings(Kind.allCases.filter(kinds.contains).map(\.rawValue)).messageArgument]
    }
}
