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
/// argument `a(ssiiudaddiiiiua(iiub)bbsub)`, for each screen:
///
/// - its connector's name, and its maker and model
/// - its width and height in pixels, before it's turned
/// - how far its picture is turned clockwise, in degrees: 0, 90, 180 or 270
/// - its scale, the scales it can have, and the one it has unless another
///   is chosen
/// - where its top left corner is among the screens, and its width and
///   height there, as it's turned, in points
/// - how often it shows a picture, in thousandths of a hertz
/// - the modes it can have: each one's width, height and rate, and whether
///   it's the one that suits it
/// - whether it's on, and whether the menu bar and the dock are on it
/// - the name of the screen it shows the same as, or an empty string
/// - whether its rate can vary: 0 when it can't, 1 when it doesn't, and 2
///   when it does
/// - whether it can be warmed for Night Light
///
/// A later version may add to the end of that. `RotateScreen` takes a
/// connector's name and degrees, `su`, `ScaleScreen` a name and one of the
/// scales, `sd`, and `SetScreenMode` a name and one of the modes, `siiu`.
/// `TurnScreen` turns one on or off and `SetScreenVariableRefresh` has its
/// rate vary or not, `sb`. `MirrorScreen` takes a name and that of the
/// screen to show the same as, or an empty string for none, `ss`,
/// `SetPrimaryScreen` a name, `s`, and `MoveScreens` each screen's name and
/// top left corner, `a(sii)`. They answer with an error when the screens
/// can't be so.
public enum ScreenList {

    public static let getScreens = DBusMember(rawValue: "GetScreens")!

    public static let screensChanged = DBusMember(rawValue: "ScreensChanged")!

    /// A method that changes the screens.
    public struct Method: Sendable {

        public let name: DBusMember

        public let signature: DBusSignature

        /// The names of the arguments, for introspection.
        public let argumentNames: [String]

        /// What its arguments ask for, or `nil` when they aren't its.
        public let request: @Sendable ([DBusMessageArgument]) -> Request?

        init(_ name: String, _ signature: String, _ argumentNames: [String], request: @escaping @Sendable ([DBusMessageArgument]) -> Request?) {
            self.name = DBusMember(rawValue: name)!
            self.signature = DBusSignature(rawValue: signature)!
            self.argumentNames = argumentNames
            self.request = request
        }

        /// One that changes the screen its first argument names.
        init(_ name: String, _ signature: String, _ argumentNames: [String], change: @escaping @Sendable (ArraySlice<DBusMessageArgument>) -> ArrangedScreen.Change?) {
            self.init(name, signature, ["screen"] + argumentNames) { arguments in
                guard case let .string(screen)? = arguments.first else { return nil }
                return change(arguments.dropFirst()).map { .change(screen, $0) }
            }
        }
    }

    /// What's asked of the screens.
    public enum Request: Equatable, Sendable {

        case change(String, ArrangedScreen.Change)

        /// Screens' top left corners, in points.
        case move([Place])

        public struct Place: Equatable, Sendable {

            public var name: String
            public var x: Int
            public var y: Int

            public init(name: String, x: Int, y: Int) {
                self.name = name
                self.x = x
                self.y = y
            }
        }

        /// The screens as asked, or `nil` when they can't be.
        public func applied(to screens: [ArrangedScreen]) -> [ArrangedScreen]? {
            switch self {
            case let .change(name, change):
                return ArrangedScreen.changing(name, change, in: screens)
            case let .move(places):
                let points = Dictionary(places.map { ($0.name, (x: $0.x, y: $0.y)) }) { _, last in last }
                return ArrangedScreen.moving(points, in: screens)
            }
        }
    }

    /// The methods that change the screens.
    public static let methods: [Method] = [
        Method("RotateScreen", "su", ["degrees"]) { arguments in
            guard case let .uint32(degrees)? = arguments.first else { return nil }
            return ScreenRotation(rawValue: degrees).map(ArrangedScreen.Change.rotation)
        },
        Method("ScaleScreen", "sd", ["scale"]) { arguments in
            guard case let .double(scale)? = arguments.first else { return nil }
            return .scale(scale)
        },
        Method("SetScreenMode", "siiu", ["width", "height", "refresh"]) { arguments in
            let arguments = Array(arguments)
            guard arguments.count == 3, case let .int32(width) = arguments[0], case let .int32(height) = arguments[1],
                  case let .uint32(refresh) = arguments[2]
            else { return nil }
            return .mode(ScreenMode(width: Int(width), height: Int(height), refresh: Int(refresh)))
        },
        Method("TurnScreen", "sb", ["on"]) { arguments in
            guard case let .boolean(isOn)? = arguments.first else { return nil }
            return .on(isOn)
        },
        Method("SetPrimaryScreen", "s", []) { _ in .primary },
        Method("MirrorScreen", "ss", ["mirrored"]) { arguments in
            guard case let .string(mirrored)? = arguments.first else { return nil }
            return .mirrored(mirrored.isEmpty ? nil : mirrored)
        },
        Method("SetScreenVariableRefresh", "sb", ["on"]) { arguments in
            guard case let .boolean(isOn)? = arguments.first else { return nil }
            return .variableRefresh(isOn)
        },
        Method("MoveScreens", "a(sii)", ["screens"]) { (arguments: [DBusMessageArgument]) -> Request? in
            guard case let .array(list)? = arguments.first else { return nil }
            return .move(list.compactMap { screen in
                guard case let .struct(structure) = screen else { return nil }
                let fields = Array(structure)
                guard fields.count == 3, case let .string(name) = fields[0], case let .int32(x) = fields[1], case let .int32(y) = fields[2]
                else { return nil }
                return Request.Place(name: name, x: Int(x), y: Int(y))
            })
        },
    ]

    /// The signature of the method's reply and of the signal.
    public static let signature = DBusSignature(rawValue: "a(ssiiudaddiiiiua(iiub)bbsub)")!

    /// The names of the arguments, for introspection.
    public static let argumentNames = ["screens"]

    /// The signal's identity, for emitting it.
    public static let screensChangedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: screensChanged
    )

    /// The method's reply and the signal's arguments.
    public static func arguments(for screens: [ArrangedScreen]) -> [DBusMessageArgument] {
        let mode = DBusSignature.ValueType.struct(.init([.int32, .int32, .uint32, .boolean])!)
        let type = DBusSignature.ValueType.struct(.init([
            .string, .string, .int32, .int32, .uint32, .double, .array(.double), .double,
            .int32, .int32, .int32, .int32, .uint32, .array(mode), .boolean, .boolean, .string, .uint32, .boolean,
        ])!)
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
                .int32(Int32(clamping: screen.x)),
                .int32(Int32(clamping: screen.y)),
                .int32(Int32(clamping: screen.width)),
                .int32(Int32(clamping: screen.height)),
                .uint32(UInt32(clamping: screen.refresh)),
                .array(DBusMessageArgument.Array(type: mode, screen.modes.compactMap { mode in
                    DBusMessageArgument.Structure([
                        .int32(Int32(clamping: mode.width)), .int32(Int32(clamping: mode.height)),
                        .uint32(UInt32(clamping: mode.refresh)), .boolean(mode.isPreferred),
                    ]).map(DBusMessageArgument.struct)
                })!),
                .boolean(screen.isOn),
                .boolean(screen.isPrimary),
                .string(screen.mirrored ?? ""),
                .uint32(screen.variableRefresh.rawValue),
                .boolean(screen.canBeTinted),
            ]).map(DBusMessageArgument.struct)
        }
        return [.array(DBusMessageArgument.Array(type: type, list)!)]
    }
}
