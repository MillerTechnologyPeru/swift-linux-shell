//
//  AppSwitcher.swift
//  CacaoShellKit
//

import DBus

/// Switching between apps with Command-Tab: the open apps, the one used
/// last first, and the one picked.
///
/// The window server has the keyboard, so it does the switching: Tab with
/// Command held picks the next app, and letting Command go brings it
/// forward. The dock shows the apps meanwhile. It's told them with the
/// `AppSwitcherChanged` signal on `org.pureswift.Cacao.WindowServer1`, each
/// time the pick changes: `asu`, the apps by their `app_id`s, and the
/// number of the one picked. With no apps, the switching is over.
public struct AppSwitcher: Equatable, Sendable {

    /// The apps' `app_id`s.
    public private(set) var apps: [String]

    /// Which of them is picked.
    public private(set) var index: Int

    public init(apps: [String] = [], index: Int = 0) {
        self.apps = apps
        self.index = apps.indices.contains(index) ? index : 0
    }

    /// Starts switching among the apps of some windows, the one used last
    /// first, or `nil` when there are none.
    ///
    /// The first pick is the app used before the one in front, so pressing
    /// the keys once goes back and forth between two. With nothing in front,
    /// as when every window is minimized, it's the one used last. Going
    /// backwards, it's the one used longest ago.
    public init?(windows: [String], focused: String?, backwards: Bool = false) {
        var apps: [String] = []
        for app in windows where !apps.contains(app) {
            apps.append(app)
        }
        guard !apps.isEmpty else { return nil }
        self.init(apps: apps)
        if backwards {
            index = apps.count - 1
        } else if apps.first == focused {
            move(by: 1)
        }
    }

    /// The app picked, or `nil` with none to pick.
    public var picked: String? {
        apps.indices.contains(index) ? apps[index] : nil
    }

    /// Picks the app some places along, around from the end to the start.
    public mutating func move(by offset: Int) {
        guard !apps.isEmpty else { return }
        index = ((index + offset) % apps.count + apps.count) % apps.count
    }
}

public extension AppSwitcher {

    static let appSwitcherChanged = DBusMember(rawValue: "AppSwitcherChanged")!

    static let signature = DBusSignature(rawValue: "asu")!

    /// The names of the arguments, for introspection.
    static let argumentNames = ["apps", "picked"]

    /// The signal's identity, for emitting it.
    static let appSwitcherChangedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: appSwitcherChanged
    )

    /// The signal's arguments.
    var arguments: [DBusMessageArgument] {
        [PortalValue.strings(apps).messageArgument, .uint32(UInt32(index))]
    }

    /// Reads the signal's arguments, or `nil` when they aren't the
    /// interface's.
    init?(arguments: [DBusMessageArgument]) {
        guard arguments.count == 2,
              case let .strings(apps)? = PortalValue(arguments[0]),
              case let .uint32(index) = arguments[1]
        else { return nil }
        self.init(apps: apps, index: Int(index))
    }
}
