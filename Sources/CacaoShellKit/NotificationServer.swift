//
//  NotificationServer.swift
//  CacaoShellKit
//

import DBus

/// A notification an app posted, to show as a banner.
public struct DesktopNotification: Identifiable, Equatable, Sendable {

    public var id: UInt32

    /// The app's name, as it gives it.
    public var appName: String

    /// An icon name or `file://` URL, or empty.
    public var appIcon: String

    public var summary: String

    public var body: String

    /// The buttons, in order. The one keyed `default` is what clicking the
    /// banner does, and isn't shown as a button.
    public var actions: [Action]

    /// How long to show the banner, in milliseconds: -1 for the server's
    /// default, 0 for until it's closed.
    public var expireTimeout: Int32

    public var urgency: Urgency

    /// Whether the app makes its own sound, or wants none, or is to make
    /// none.
    public var isSilent: Bool

    /// The app the settings' rules go by: its desktop entry's ID, or its
    /// name where it has none.
    public var appID: String

    /// Whether it's gone once its banner is, in place of staying in the
    /// list.
    public var isTransient: Bool

    /// Whether it stays after one of its actions is chosen.
    public var isResident: Bool

    /// Whether a banner shows it, or only the list.
    public var showsBanner = true

    public struct Action: Equatable, Sendable {
        public var key: String
        public var label: String

        public init(key: String, label: String) {
            self.key = key
            self.label = label
        }
    }

    /// The `urgency` hint.
    public enum Urgency: UInt8, Sendable {
        case low = 0
        case normal = 1
        /// Stays until closed.
        case critical = 2
    }

    public init(
        id: UInt32,
        appName: String,
        appIcon: String = "",
        summary: String,
        body: String = "",
        actions: [Action] = [],
        expireTimeout: Int32 = -1,
        urgency: Urgency = .normal,
        isSilent: Bool = false,
        appID: String = "",
        isTransient: Bool = false,
        isResident: Bool = false
    ) {
        self.id = id
        self.appName = appName
        self.appIcon = appIcon
        self.summary = summary
        self.body = body
        self.actions = actions
        self.expireTimeout = expireTimeout
        self.urgency = urgency
        self.isSilent = isSilent
        self.appID = appID.isEmpty ? appName : appID
        self.isTransient = isTransient
        self.isResident = isResident
    }

    /// Whether clicking the banner does something.
    public var hasDefaultAction: Bool {
        actions.contains { $0.key == "default" }
    }

    /// The actions shown as buttons.
    public var buttons: [Action] {
        actions.filter { $0.key != "default" }
    }
}

/// Why a notification closed, as `NotificationClosed` gives it.
public enum NotificationCloseReason: UInt32, Sendable {
    case expired = 1
    /// The user dismissed it, or chose one of its actions.
    case dismissed = 2
    /// The app called `CloseNotification`.
    case closedByCall = 3
    case undefined = 4
}

/// The desktop's notification server, `org.freedesktop.Notifications`, as
/// the Desktop Notifications Specification 1.2 has it. The menu bar runs
/// one and shows its notifications as banners, unless another process
/// already owns the name.
///
/// The server keeps no UI of its own: `events` says what to show and when
/// to stop, and the UI calls `close` and `invoke` back.
public actor NotificationServer {

    /// What the UI is told.
    public enum Event: Sendable {
        /// A notification to show, or to show again in place of the one
        /// with the same `id`.
        case posted(DesktopNotification)
        /// A notification to stop showing.
        case closed(id: UInt32)
    }

    public let connection: DBusConnection

    public nonisolated let events: AsyncStream<Event>

    private let continuation: AsyncStream<Event>.Continuation

    /// How many notifications are kept. The oldest go first.
    static let limit = 50

    /// The notifications not closed yet, the newest first: those with a
    /// banner, and those kept in the list after it.
    public private(set) var kept: [DesktopNotification] = []

    /// The IDs of those.
    public var open: Set<UInt32> { Set(kept.map(\.id)) }

    /// What the settings have apps do.
    private var rules = NotificationRules()

    /// The desktop entry's ID for an app, by the `desktop-entry` hint it
    /// gives, if any, and its name.
    private let entryID: @Sendable (_ hint: String?, _ name: String) async -> String?

    private var nextID: UInt32 = 1

    public init(
        connection: DBusConnection,
        entryID: @escaping @Sendable (_ hint: String?, _ name: String) async -> String? = { hint, _ in hint }
    ) {
        self.connection = connection
        self.entryID = entryID
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
    }

    /// Serves the interface and asks for its name.
    ///
    /// - Returns: Whether this process now owns the name. If another
    ///   process does, nothing is served.
    @discardableResult
    public func start() async throws -> Bool {
        await connection.export(DBusExportedObject([implementation(), lockScreenInterface()]), at: ShellDBus.notificationsPath)
        let result = try await connection.requestName(ShellDBus.notificationsName)
        guard result == .primaryOwner || result == .alreadyOwner else {
            await connection.unexport(at: ShellDBus.notificationsPath)
            return false
        }
        return true
    }

    // MARK: From the UI

    /// Follows the settings from here on.
    public func follow(_ rules: NotificationRules) async {
        guard rules != self.rules else { return }
        self.rules = rules
        await lockScreenChanged()
    }

    /// A notification's banner went away by itself. It stays in the list,
    /// unless its app wants it gone.
    public func bannerEnded(_ id: UInt32) async {
        guard let notification = kept.first(where: { $0.id == id }), notification.isTransient else { return }
        await close(id, reason: .expired)
    }

    /// Closes every notification, as dismissed.
    public func closeAll() async {
        for id in kept.map(\.id) {
            await close(id, reason: .dismissed)
        }
    }

    /// Closes a notification, and tells its app why.
    public func close(_ id: UInt32, reason: NotificationCloseReason) async {
        guard let index = kept.firstIndex(where: { $0.id == id }) else { return }
        kept.remove(at: index)
        continuation.yield(.closed(id: id))
        try? await connection.emit(Self.notificationClosed, arguments: [.uint32(id), .uint32(reason.rawValue)])
        await lockScreenChanged()
    }

    /// The user chose one of a notification's actions, or clicked a banner
    /// with a default one. The notification closes, as dismissed, unless
    /// its app has it stay.
    public func invoke(_ id: UInt32, action key: String) async {
        guard let notification = kept.first(where: { $0.id == id }) else { return }
        try? await connection.emit(Self.actionInvoked, arguments: [.uint32(id), .string(key)])
        guard !notification.isResident else { return }
        await close(id, reason: .dismissed)
    }

    // MARK: From apps

    /// Posts a notification from `Notify`'s arguments, and returns its ID.
    func post(_ arguments: [DBusMessageArgument]) async throws -> UInt32 {
        guard arguments.count == 8,
              case let .string(appName) = arguments[0],
              case let .uint32(replacesID) = arguments[1],
              case let .string(appIcon) = arguments[2],
              case let .string(summary) = arguments[3],
              case let .string(body) = arguments[4],
              case let .array(actionList) = arguments[5],
              case let .int32(expireTimeout) = arguments[7]
        else {
            throw DBusError(name: .invalidArguments, message: "Notify takes susssasa{sv}i")
        }
        // Actions come as pairs: a key, then its label.
        let strings = actionList.compactMap(\.stringValue)
        var actions: [DesktopNotification.Action] = []
        var index = 0
        while index + 1 < strings.count {
            actions.append(.init(key: strings[index], label: strings[index + 1]))
            index += 2
        }
        var urgency = DesktopNotification.Urgency.normal
        var isSilent = false
        var isTransient = false
        var isResident = false
        var entryHint: String?
        if case let .dictionary(hints) = arguments[6] {
            for entry in hints {
                var value = entry.value
                if case let .variant(variant) = value {
                    value = variant.element
                }
                switch (entry.key.stringValue, value) {
                case let ("urgency", .byte(byte)):
                    urgency = DesktopNotification.Urgency(rawValue: byte) ?? urgency
                case let ("suppress-sound", .boolean(isOn)):
                    isSilent = isOn
                case let ("transient", .boolean(isOn)):
                    isTransient = isOn
                case let ("resident", .boolean(isOn)):
                    isResident = isOn
                case let ("desktop-entry", .string(entry)) where !entry.isEmpty:
                    // Some give the file's name.
                    entryHint = entry.hasSuffix(".desktop") ? String(entry.dropLast(8)) : entry
                default:
                    break
                }
            }
        }
        let appID = await entryID(entryHint, appName) ?? entryHint ?? appName
        let id: UInt32
        let replaced = kept.firstIndex { $0.id == replacesID }
        if replaced != nil {
            id = replacesID
        } else {
            id = nextID
            nextID = nextID == .max ? 1 : nextID + 1
        }
        // An app that's to show nothing isn't told so: it has its ID.
        guard rules.allows(appID) else { return id }
        var notification = DesktopNotification(
            id: id,
            appName: appName,
            appIcon: appIcon,
            summary: summary,
            body: body,
            actions: actions,
            expireTimeout: expireTimeout,
            urgency: urgency,
            isSilent: isSilent || !rules.makesSound(appID),
            appID: appID,
            isTransient: isTransient,
            isResident: isResident
        )
        // What's critical is shown whatever the settings are.
        notification.showsBanner = urgency == .critical || rules.showsBanner(appID)
        if let replaced {
            kept.remove(at: replaced)
        }
        kept.insert(notification, at: 0)
        continuation.yield(.posted(notification))
        if !notification.showsBanner, isTransient {
            // With no banner there's nowhere for it to be.
            await close(id, reason: .expired)
        }
        while kept.count > Self.limit, let oldest = kept.last {
            await close(oldest.id, reason: .expired)
        }
        await lockScreenChanged()
        return id
    }

    // MARK: The interface

    static let notificationClosed = DBusMessage.Signal(
        path: ShellDBus.notificationsPath,
        interface: ShellDBus.notificationsInterface,
        name: DBusMember(rawValue: "NotificationClosed")!
    )

    static let actionInvoked = DBusMessage.Signal(
        path: ShellDBus.notificationsPath,
        interface: ShellDBus.notificationsInterface,
        name: DBusMember(rawValue: "ActionInvoked")!
    )

    /// What the server can show.
    static let capabilities = ["actions", "body"]

    private func implementation() -> DBusInterfaceImplementation {
        DBusInterfaceImplementation(
            name: ShellDBus.notificationsInterface,
            methods: [
                .init(
                    name: DBusMember(rawValue: "GetCapabilities")!,
                    outputSignature: DBusSignature(rawValue: "as")!,
                    outputNames: ["capabilities"]
                ) { _ in
                    [.array(DBusMessageArgument.Array(type: .string, Self.capabilities.map { .string($0) })!)]
                },
                .init(
                    name: DBusMember(rawValue: "Notify")!,
                    inputSignature: DBusSignature(rawValue: "susssasa{sv}i")!,
                    outputSignature: DBusSignature(rawValue: "u")!,
                    inputNames: ["app_name", "replaces_id", "app_icon", "summary", "body", "actions", "hints", "expire_timeout"],
                    outputNames: ["id"]
                ) { [weak self] call in
                    guard let self else { return [.uint32(0)] }
                    return [.uint32(try await self.post(call.arguments))]
                },
                .init(
                    name: DBusMember(rawValue: "CloseNotification")!,
                    inputSignature: DBusSignature(rawValue: "u")!,
                    inputNames: ["id"]
                ) { [weak self] call in
                    if case let .uint32(id)? = call.arguments.first {
                        await self?.close(id, reason: .closedByCall)
                    }
                    return []
                },
                .init(
                    name: DBusMember(rawValue: "GetServerInformation")!,
                    outputSignature: DBusSignature(rawValue: "ssss")!,
                    outputNames: ["name", "vendor", "version", "spec_version"]
                ) { _ in
                    [.string("Cacao"), .string("PureSwift"), .string("1.0"), .string("1.2")]
                },
            ],
            signals: [
                .init(
                    name: DBusMember(rawValue: "NotificationClosed")!,
                    signature: DBusSignature(rawValue: "uu")!,
                    argumentNames: ["id", "reason"]
                ),
                .init(
                    name: DBusMember(rawValue: "ActionInvoked")!,
                    signature: DBusSignature(rawValue: "us")!,
                    argumentNames: ["id", "action_key"]
                ),
            ]
        )
    }

    // MARK: The lock screen

    /// What the lock screen may show, the newest first.
    var onLockScreen: [LockScreenNotification] {
        kept.compactMap { notification in
            guard rules.showsOnLockScreen(notification.appID) else { return nil }
            let showsDetails = rules.showsDetailsOnLockScreen(notification.appID)
            return LockScreenNotification(
                id: notification.id,
                appName: notification.appName,
                summary: showsDetails ? notification.summary : "",
                body: showsDetails ? notification.body : ""
            )
        }
    }

    private func lockScreenChanged() async {
        try? await connection.emit(LockScreenNotification.changed, arguments: [])
    }

    /// The shell's own interface, for the lock screen, which is a program
    /// of its own.
    private func lockScreenInterface() -> DBusInterfaceImplementation {
        DBusInterfaceImplementation(
            name: LockScreenNotification.interface,
            methods: [
                .init(
                    name: LockScreenNotification.method,
                    outputSignature: LockScreenNotification.signature,
                    outputNames: ["notifications"]
                ) { [weak self] _ in
                    [LockScreenNotification.argument(await self?.onLockScreen ?? [])]
                }
            ],
            signals: [
                .init(name: LockScreenNotification.changed.name, signature: DBusSignature(rawValue: "")!, argumentNames: [])
            ]
        )
    }
}
