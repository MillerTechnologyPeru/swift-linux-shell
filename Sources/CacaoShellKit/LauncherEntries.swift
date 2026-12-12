//
//  LauncherEntries.swift
//  CacaoShellKit
//

import DBus

/// What an app asked its launcher to show, through
/// `com.canonical.Unity.LauncherEntry`: a count badge, a progress bar,
/// urgency, a menu and a picture for its icon.
public struct LauncherEntryState: Equatable, Sendable {

    public var count: Int64 = 0

    public var isCountVisible = false

    /// Words for the badge where the app shows no count, such as "New":
    /// `x-badge-label`, which Perry sends for a Mac app's badge that isn't a
    /// number. Empty for none.
    public var label = ""

    /// From 0 to 1.
    public var progress: Double = 0

    public var isProgressVisible = false

    /// The app wants attention.
    public var isUrgent = false

    /// A PNG the app drew to show in place of its icon: `x-icon-png`, which
    /// Perry sends for the view a Mac app puts on its dock tile. Empty for
    /// none.
    public var icon = [UInt8]()

    /// A `com.canonical.dbusmenu` object for the launcher's menu, on the
    /// app's connection.
    public var quicklist: DBusObjectPath?

    /// The app's connection: the unique bus name its updates come from.
    public var sender: String?

    public init() { }

    /// Where the launcher's menu is read from, once the app has named one
    /// and its connection is known.
    public var menuAddress: LauncherMenuAddress? {
        guard let quicklist, let sender else { return nil }
        return LauncherMenuAddress(service: sender, path: quicklist)
    }

    /// The badge's text, or nil when the app shows none.
    public var badge: String? {
        guard isCountVisible else { return label.isEmpty ? nil : label }
        return count > 999 ? "999+" : String(count)
    }

    /// How many pixels wide the icon's picture is, from the PNG's header, or
    /// nil where there's no picture or it isn't a PNG.
    public var iconPixelWidth: Int? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        // The signature, then the header chunk's length and name, then the
        // width, most significant byte first.
        guard icon.count >= 24, Array(icon[0 ..< 8]) == signature, Array(icon[12 ..< 16]) == Array("IHDR".utf8) else { return nil }
        let width = icon[16 ..< 20].reduce(0) { $0 << 8 | Int($1) }
        return width > 0 ? width : nil
    }

    /// Whether there's anything to show.
    public var isEmpty: Bool {
        badge == nil && !isProgressVisible && !isUrgent && iconPixelWidth == nil
    }

    /// Takes the properties an `Update` signal carries. Each update changes
    /// only the properties it names.
    public mutating func apply(_ properties: DBusMessageArgument.Dictionary) {
        for entry in properties {
            guard let key = entry.key.stringValue else { continue }
            var value = entry.value
            if case let .variant(variant) = value {
                value = variant.element
            }
            switch (key, value) {
            case let ("count", .int64(count)):
                self.count = count
            case let ("count", .int32(count)):
                self.count = Int64(count)
            case let ("count", .uint32(count)):
                self.count = Int64(count)
            case let ("count-visible", .boolean(visible)):
                isCountVisible = visible
            case let ("progress", .double(progress)):
                self.progress = min(max(progress, 0), 1)
            case let ("progress-visible", .boolean(visible)):
                isProgressVisible = visible
            case let ("x-badge-label", .string(label)):
                self.label = label
            case let ("urgent", .boolean(urgent)):
                isUrgent = urgent
            case let ("x-icon-png", .array(bytes)):
                icon = bytes.compactMap {
                    guard case let .byte(byte) = $0 else { return nil }
                    return byte
                }
            case let ("quicklist", .string(path)):
                quicklist = DBusObjectPath(rawValue: path)
            case let ("quicklist", .objectPath(path)):
                quicklist = path
            default:
                break
            }
        }
    }
}

/// Where an app serves its launcher menu: a `com.canonical.dbusmenu` object
/// on its connection.
public struct LauncherMenuAddress: Hashable, Sendable {

    /// The app's unique bus name.
    public var service: String

    public var path: DBusObjectPath

    public init(service: String, path: DBusObjectPath) {
        self.service = service
        self.path = path
    }
}

/// Follows apps' launcher entries for the dock: badges, progress,
/// urgency and menus, by the desktop file ID of the app they're for.
///
/// Apps emit `com.canonical.Unity.LauncherEntry.Update` from any object
/// path, with their `application://<id>.desktop` URI. An app's entries go
/// away when it leaves the bus, so a badge never outlives its app.
///
/// An app that sends none can still be known to be running with every
/// window closed: one that owns its `app_id` as a bus name, as GTK and KDE
/// apps do, is given an entry with nothing on it once it has shown a
/// window, which lasts as long as it owns the name.
public actor LauncherEntries {

    public let connection: DBusConnection

    /// Each app's state, by desktop file ID.
    public private(set) var entries = [String: LauncherEntryState]()

    /// The connection each entry came from.
    private var senders = [String: String]()

    private var continuation: AsyncStream<[String: LauncherEntryState]>.Continuation?

    private var following: [Task<Void, Never>] = []

    public init(connection: DBusConnection) {
        self.connection = connection
    }

    /// Starts following entries.
    ///
    /// - Returns: Every entry after each change, starting with the current
    ///   ones.
    public func start() async throws -> AsyncStream<[String: LauncherEntryState]> {
        let updates = try await connection.signals(
            interface: ShellDBus.launcherEntryInterface,
            member: DBusMember(rawValue: "Update")!
        )
        let owners = try await connection.signals(
            interface: DBusWellKnown.busInterface,
            member: DBusMember(rawValue: "NameOwnerChanged")!,
            sender: DBusWellKnown.busName
        )
        let (stream, continuation) = AsyncStream.makeStream(of: [String: LauncherEntryState].self)
        self.continuation = continuation
        continuation.yield(entries)
        following = [
            Task { [weak self] in
                for await message in updates {
                    await self?.update(message)
                }
            },
            Task { [weak self] in
                for await message in owners {
                    guard message.arguments.count == 3,
                          case let .string(name) = message.arguments[0],
                          case let .string(newOwner) = message.arguments[2],
                          newOwner.isEmpty
                    else { continue }
                    await self?.left(name)
                }
            },
        ]
        return stream
    }

    public func stop() {
        following.forEach { $0.cancel() }
        following = []
        continuation?.finish()
        continuation = nil
    }

    /// The desktop file ID in an `application://` URI: `firefox` for
    /// `application://firefox.desktop`.
    public static func desktopID(appURI: String) -> String? {
        let prefix = "application://"
        guard appURI.hasPrefix(prefix) else { return nil }
        var id = String(appURI.dropFirst(prefix.count))
        if id.hasSuffix(".desktop") {
            id.removeLast(".desktop".count)
        }
        return id.isEmpty ? nil : id
    }

    /// Where an app serves `org.freedesktop.Application`: its ID with a
    /// slash for each dot and an underscore for each hyphen,
    /// `/org/gnome/Nautilus` for `org.gnome.Nautilus`.
    public static func applicationPath(desktopID: String) -> DBusObjectPath? {
        guard !desktopID.isEmpty else { return nil }
        let path = "/" + desktopID.map { $0 == "." ? "/" : $0 == "-" ? "_" : String($0) }.joined()
        return DBusObjectPath(rawValue: path)
    }

    /// Asks a running app to come forward, as launching it again would:
    /// `org.freedesktop.Application.Activate` on the connection its entry
    /// came from.
    ///
    /// - Returns: Whether the app took the call. One that doesn't serve the
    ///   interface doesn't.
    @discardableResult
    public func activate(_ id: String) async -> Bool {
        guard let sender = senders[id].flatMap({ DBusBusName(rawValue: $0) }),
              let path = Self.applicationPath(desktopID: id),
              let platformData = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant)
        else { return false }
        let reply = try? await connection.callMethod(
            destination: sender,
            path: path,
            interface: ShellDBus.applicationInterface,
            method: DBusMember(rawValue: "Activate")!,
            arguments: [.dictionary(platformData)]
        )
        return reply != nil
    }

    /// An app showed a window. If it has no entry and owns its `app_id` as
    /// a bus name, it is given one with nothing to show, so the dock knows
    /// it is running after its windows close.
    public func sawWindow(appID: String) async {
        guard entries[appID] == nil, appID.contains("."), let name = DBusBusName(rawValue: appID),
              let owner = try? await connection.getNameOwner(name)
        else { return }
        // It may have sent an entry of its own meanwhile.
        guard entries[appID] == nil else { return }
        var state = LauncherEntryState()
        state.sender = owner.rawValue
        senders[appID] = owner.rawValue
        entries[appID] = state
        continuation?.yield(entries)
    }

    private func update(_ message: DBusMessage) {
        guard message.arguments.count == 2,
              case let .string(uri) = message.arguments[0],
              case let .dictionary(properties) = message.arguments[1],
              let id = Self.desktopID(appURI: uri)
        else { return }
        var state = entries[id] ?? LauncherEntryState()
        state.apply(properties)
        if let sender = message.sender?.rawValue {
            senders[id] = sender
            state.sender = sender
        }
        entries[id] = state
        continuation?.yield(entries)
    }

    /// An app left the bus: its entries go.
    private func left(_ name: String) {
        let gone = senders.filter { $0.value == name }.map(\.key)
        guard !gone.isEmpty else { return }
        for id in gone {
            entries[id] = nil
            senders[id] = nil
        }
        continuation?.yield(entries)
    }
}
