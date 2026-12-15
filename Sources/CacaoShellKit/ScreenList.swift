//
//  ScreenList.swift
//  CacaoShellKit
//

import DBus

/// The screens, as the window server tells Settings.
///
/// The window server serves them on `org.pureswift.Cacao.WindowServer1`:
/// the `GetScreens` method returns them, and the `ScreensChanged` signal
/// carries them each time one comes, goes or is arranged. Both use the
/// argument `a(ssiiudadd)`, for each screen:
///
/// - its connector's name, and its maker and model
/// - its width and height in pixels, before it's turned
/// - how far its picture is turned clockwise, in degrees: 0, 90, 180 or 270
/// - its scale, the scales it can have, and the one it has unless another
///   is chosen
///
/// `RotateScreen` takes a connector's name and degrees, `su`, and
/// `ScaleScreen` a name and one of the scales, `sd`. Both answer with an
/// error when the screen can't be so.
public enum ScreenList {

    public static let getScreens = DBusMember(rawValue: "GetScreens")!

    public static let rotateScreen = DBusMember(rawValue: "RotateScreen")!

    public static let scaleScreen = DBusMember(rawValue: "ScaleScreen")!

    public static let screensChanged = DBusMember(rawValue: "ScreensChanged")!

    /// The signature of the method's reply and of the signal.
    public static let signature = DBusSignature(rawValue: "a(ssiiudadd)")!

    /// The names of the arguments, for introspection.
    public static let argumentNames = ["screens"]

    public static let rotateSignature = DBusSignature(rawValue: "su")!

    public static let rotateArgumentNames = ["screen", "degrees"]

    public static let scaleSignature = DBusSignature(rawValue: "sd")!

    public static let scaleArgumentNames = ["screen", "scale"]

    /// The signal's identity, for emitting it.
    public static let screensChangedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: screensChanged
    )

    /// The method's reply and the signal's arguments.
    public static func arguments(for screens: [ArrangedScreen]) -> [DBusMessageArgument] {
        let type = DBusSignature.ValueType.struct(
            .init([.string, .string, .int32, .int32, .uint32, .double, .array(.double), .double])!
        )
        let list = screens.compactMap { screen in
            DBusMessageArgument.Structure([
                .string(screen.name),
                .string(screen.model),
                .int32(Int32(clamping: screen.pixelWidth)),
                .int32(Int32(clamping: screen.pixelHeight)),
                .uint32(screen.rotation.rawValue),
                .double(ScreenScale.choice(screen.scale, pixelWidth: screen.pixelWidth, pixelHeight: screen.pixelHeight) ?? screen.scale),
                .array(DBusMessageArgument.Array(type: .double, screen.scaleChoices.map(DBusMessageArgument.double))!),
                .double(screen.automaticScale),
            ]).map(DBusMessageArgument.struct)
        }
        return [.array(DBusMessageArgument.Array(type: type, list)!)]
    }

    /// Reads `RotateScreen`'s or `ScaleScreen`'s arguments, or `nil` when
    /// they aren't either's.
    public static func change(from arguments: [DBusMessageArgument]) -> (name: String, change: ArrangedScreen.Change)? {
        guard arguments.count == 2, case let .string(name) = arguments[0] else { return nil }
        switch arguments[1] {
        case let .uint32(degrees):
            return ScreenRotation(rawValue: degrees).map { (name, .rotation($0)) }
        case let .double(scale):
            return (name, .scale(scale))
        default:
            return nil
        }
    }
}
