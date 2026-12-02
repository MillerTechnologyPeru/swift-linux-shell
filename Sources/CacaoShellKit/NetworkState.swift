//
//  NetworkState.swift
//  CacaoShellKit
//

import DBus

/// How the computer reaches the network, as NetworkManager describes it.
public struct NetworkState: Equatable, Sendable {

    /// What the connection that reaches the network runs over.
    public enum Link: Equatable, Sendable {
        case none
        case wired
        case wifi
        /// A modem, a tether, a VPN and the rest.
        case other
    }

    /// NetworkManager's `Connectivity`: how far the network reaches.
    public enum Connectivity: UInt32, Equatable, Sendable {
        case unknown = 0
        case none
        /// Behind a page that asks to sign in.
        case portal
        case limited
        case full
    }

    /// Whether NetworkManager answers. Without it there's nothing to show.
    public var isAvailable = false

    public var link = Link.none

    /// Whether a connection is being made.
    public var isConnecting = false

    public var connectivity = Connectivity.unknown

    /// The Wi-Fi network's name, or the connection's for other links.
    public var name: String?

    /// The Wi-Fi signal, from 0 to 100.
    public var strength: UInt8?

    public init() { }

    /// The state from the properties of the manager, of its primary
    /// connection, and of that connection's access point when it's Wi-Fi.
    public init(
        manager: [String: DBusMessageArgument]?,
        connection: [String: DBusMessageArgument]? = nil,
        accessPoint: [String: DBusMessageArgument]? = nil
    ) {
        guard let manager else { return }
        isAvailable = true
        // 40 is connecting; 50 and up are connected, and the rest aren't.
        if case let .uint32(state)? = manager["State"] {
            isConnecting = state == 40
        }
        if case let .uint32(value)? = manager["Connectivity"] {
            connectivity = Connectivity(rawValue: value) ?? .unknown
        }
        if case let .string(type)? = manager["PrimaryConnectionType"] {
            switch type {
            case "": link = .none
            case "802-3-ethernet": link = .wired
            case "802-11-wireless": link = .wifi
            default: link = .other
            }
        }
        guard link != .none else { return }
        if case let .string(id)? = connection?["Id"], !id.isEmpty {
            name = id
        }
        guard link == .wifi, let accessPoint else { return }
        if case let .array(bytes)? = accessPoint["Ssid"] {
            let ssid = String(decoding: bytes.compactMap { argument -> UInt8? in
                guard case let .byte(byte) = argument else { return nil }
                return byte
            }, as: UTF8.self)
            if !ssid.isEmpty {
                name = ssid
            }
        }
        if case let .byte(value)? = accessPoint["Strength"] {
            strength = min(value, 100)
        }
    }

    /// The object a manager's or a connection's property points at, or
    /// `nil` when it points at nothing, which NetworkManager writes as `/`.
    static func object(_ properties: [String: DBusMessageArgument]?, _ key: String) -> DBusObjectPath? {
        guard case let .objectPath(path)? = properties?[key], path.rawValue != "/" else { return nil }
        return path
    }

    public var symbolName: String {
        switch link {
        case .none: "wifi.slash"
        case .wired: "arrow.left.arrow.right"
        case .wifi: "wifi"
        case .other: "globe"
        }
    }

    public var title: String {
        switch link {
        case .none: isConnecting ? "Connecting…" : "Not Connected"
        case .wired: "Ethernet: Connected"
        case .wifi: "Wi-Fi: \(name ?? "Connected")"
        case .other: "\(name ?? "Network"): Connected"
        }
    }

    /// What's wrong with a connection that doesn't reach the internet.
    public var detail: String? {
        guard link != .none else { return nil }
        switch connectivity {
        case .portal: return "Sign-In Required"
        case .none, .limited: return "No Internet Access"
        case .unknown, .full: return nil
        }
    }

    public var signalTitle: String? {
        guard link == .wifi, let strength else { return nil }
        return "Signal: \(strength)%"
    }
}

/// Follows the network for the menu bar: NetworkManager, the connection the
/// computer reaches the network through, and its Wi-Fi access point, whose
/// signal changes.
public actor NetworkMonitor {

    public let connection: DBusConnection

    public let service: DBusBusName

    public private(set) var state = NetworkState()

    /// An object being followed, and its properties as last known.
    private struct Followed {
        var path: DBusObjectPath
        var object: ObjectProperties
        var following: Task<Void, Never>
        var properties: ObjectProperties.Properties?
    }

    /// A followed object's properties changed. They're handled one at a
    /// time, in the order they came.
    private enum Event: Sendable {
        case manager(ObjectProperties.Properties?)
        case connection(DBusObjectPath, ObjectProperties.Properties?)
        case accessPoint(DBusObjectPath, ObjectProperties.Properties?)
    }

    private var manager: Followed?

    /// The manager's primary connection.
    private var active: Followed?

    /// The primary connection's access point.
    private var accessPoint: Followed?

    private var events: AsyncStream<Event>.Continuation?

    private var handling: Task<Void, Never>?

    private var continuation: AsyncStream<NetworkState>.Continuation?

    public init(connection: DBusConnection, service: DBusBusName = ShellDBus.networkManagerName) {
        self.connection = connection
        self.service = service
    }

    /// Starts following the network.
    ///
    /// - Returns: The state after each change, starting with the current
    ///   one.
    public func start() async throws -> AsyncStream<NetworkState> {
        let (events, eventContinuation) = AsyncStream.makeStream(of: Event.self)
        self.events = eventContinuation
        manager = try await follow(ShellDBus.networkManagerPath, interface: ShellDBus.networkManagerInterface) {
            .manager($0)
        }
        handling = Task { [weak self] in
            for await event in events {
                await self?.handle(event)
            }
        }
        let (stream, continuation) = AsyncStream.makeStream(of: NetworkState.self)
        self.continuation = continuation
        continuation.yield(state)
        return stream
    }

    public func stop() async {
        handling?.cancel()
        handling = nil
        events?.finish()
        events = nil
        for followed in [manager, active, accessPoint] {
            await unfollow(followed)
        }
        manager = nil
        active = nil
        accessPoint = nil
        continuation?.finish()
        continuation = nil
    }

    private func handle(_ event: Event) async {
        switch event {
        case let .manager(properties):
            manager?.properties = properties
            let path = NetworkState.object(properties, "PrimaryConnection")
            if path != active?.path {
                await unfollow(active)
                active = nil
                await setAccessPoint(nil)
                if let path {
                    active = try? await follow(path, interface: ShellDBus.networkActiveConnectionInterface) {
                        .connection(path, $0)
                    }
                }
            }
        case let .connection(path, properties):
            guard active?.path == path else { return }
            active?.properties = properties
            var accessPoint: DBusObjectPath?
            if case let .string(type)? = properties?["Type"], type == "802-11-wireless" {
                accessPoint = NetworkState.object(properties, "SpecificObject")
            }
            await setAccessPoint(accessPoint)
        case let .accessPoint(path, properties):
            guard accessPoint?.path == path else { return }
            accessPoint?.properties = properties
        }
        let state = NetworkState(
            manager: manager?.properties,
            connection: active?.properties,
            accessPoint: accessPoint?.properties
        )
        guard state != self.state else { return }
        self.state = state
        continuation?.yield(state)
    }

    private func setAccessPoint(_ path: DBusObjectPath?) async {
        guard path != accessPoint?.path else { return }
        await unfollow(accessPoint)
        accessPoint = nil
        if let path {
            accessPoint = try? await follow(path, interface: ShellDBus.networkAccessPointInterface) {
                .accessPoint(path, $0)
            }
        }
    }

    /// Follows an object, whose changes come back as events.
    private func follow(
        _ path: DBusObjectPath,
        interface: DBusInterface,
        event: @escaping @Sendable (ObjectProperties.Properties?) -> Event
    ) async throws -> Followed {
        let object = ObjectProperties(connection: connection, service: service, path: path, interface: interface)
        let updates = try await object.start()
        let events = events
        return Followed(
            path: path,
            object: object,
            following: Task {
                for await properties in updates {
                    events?.yield(event(properties))
                }
            }
        )
    }

    private func unfollow(_ followed: Followed?) async {
        guard let followed else { return }
        followed.following.cancel()
        await followed.object.stop()
    }
}
