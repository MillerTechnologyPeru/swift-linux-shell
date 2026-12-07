//
//  WiFiNetworks.swift
//  CacaoShellKit
//

import DBus

/// A Wi-Fi network in range, as NetworkManager's access points describe
/// it: every access point with one name is one network.
public struct WiFiNetwork: Identifiable, Equatable, Sendable {

    /// What it takes to join.
    public enum Security: Equatable, Sendable {
        /// Nothing.
        case open
        /// A password, WPA or WPA2.
        case password
        /// A password, WPA3.
        case sae
        /// Something the menu bar can't ask for: a name and a password
        /// from an organization, or WEP.
        case other
    }

    /// The network's name.
    public var ssid: String

    /// The signal of its strongest access point, from 0 to 100.
    public var strength: UInt8

    public var security: Security

    /// Whether the computer is on it.
    public var isActive: Bool

    /// Its strongest access point, and the device that hears it.
    public var accessPoint: DBusObjectPath

    public var device: DBusObjectPath

    /// The connection saved for it, when it's been joined before.
    public var saved: DBusObjectPath?

    public var id: String { ssid }

    public init(
        ssid: String,
        strength: UInt8,
        security: Security,
        isActive: Bool = false,
        accessPoint: DBusObjectPath,
        device: DBusObjectPath,
        saved: DBusObjectPath? = nil
    ) {
        self.ssid = ssid
        self.strength = strength
        self.security = security
        self.isActive = isActive
        self.accessPoint = accessPoint
        self.device = device
        self.saved = saved
    }

    /// Whether joining needs a password that isn't saved.
    public var needsPassword: Bool {
        saved == nil && (security == .password || security == .sae)
    }

    /// Whether the menu bar can join it.
    public var canJoin: Bool {
        saved != nil || security != .other
    }

    /// What it takes to join an access point, from its `Flags`, `WpaFlags`
    /// and `RsnFlags`.
    public static func security(flags: UInt32, wpa: UInt32, rsn: UInt32) -> Security {
        let keys = wpa | rsn
        // Key management: 0x100 is a shared password, 0x200 is 802.1X,
        // and 0x400 is SAE.
        if keys & 0x200 != 0 {
            return .other
        }
        if keys & 0x100 != 0 {
            return .password
        }
        if keys & 0x400 != 0 {
            return .sae
        }
        if keys != 0 {
            return .other
        }
        // Privacy with no WPA is WEP.
        return flags & 0x1 != 0 ? .other : .open
    }
}

/// The computer's Wi-Fi: whether it has any, whether it's on, and the
/// networks in range.
public struct WiFiState: Equatable, Sendable {

    /// Whether the computer has a Wi-Fi device.
    public var hasDevice = false

    /// Whether Wi-Fi is on. A switch on the computer can hold it off.
    public var isEnabled = false

    /// The network the computer is on first, then the rest by signal.
    public var networks: [WiFiNetwork] = []

    public init() { }

    /// An access point as it's read: where it is, and its properties.
    public struct AccessPoint: Sendable {
        public var path: DBusObjectPath
        public var device: DBusObjectPath
        public var properties: [String: DBusMessageArgument]
        public var isActive: Bool

        public init(path: DBusObjectPath, device: DBusObjectPath, properties: [String: DBusMessageArgument], isActive: Bool = false) {
            self.path = path
            self.device = device
            self.properties = properties
            self.isActive = isActive
        }
    }

    /// The networks access points make: one for each name, with its
    /// strongest access point, and no network for one that hides its name.
    public static func networks(from accessPoints: [AccessPoint], saved: [String: DBusObjectPath]) -> [WiFiNetwork] {
        var networks: [String: WiFiNetwork] = [:]
        for accessPoint in accessPoints {
            guard let ssid = ssid(accessPoint.properties["Ssid"]), !ssid.isEmpty else { continue }
            func number(_ key: String) -> UInt32 {
                if case let .uint32(value)? = accessPoint.properties[key] { return value }
                return 0
            }
            var strength: UInt8 = 0
            if case let .byte(value)? = accessPoint.properties["Strength"] {
                strength = min(value, 100)
            }
            var network = WiFiNetwork(
                ssid: ssid,
                strength: strength,
                security: WiFiNetwork.security(flags: number("Flags"), wpa: number("WpaFlags"), rsn: number("RsnFlags")),
                isActive: accessPoint.isActive,
                accessPoint: accessPoint.path,
                device: accessPoint.device,
                saved: saved[ssid]
            )
            if let other = networks[ssid] {
                // The access point the computer is on, or else the
                // strongest, stands for the network.
                let keepsOther = other.isActive || (!network.isActive && other.strength >= network.strength)
                if keepsOther {
                    network = other
                }
            }
            networks[ssid] = network
        }
        return networks.values.sorted {
            if $0.isActive != $1.isActive {
                return $0.isActive
            }
            if $0.strength != $1.strength {
                return $0.strength > $1.strength
            }
            return $0.ssid < $1.ssid
        }
    }

    /// A network's name from the bytes NetworkManager gives.
    public static func ssid(_ argument: DBusMessageArgument?) -> String? {
        guard case let .array(bytes)? = argument else { return nil }
        return String(decoding: bytes.compactMap { element -> UInt8? in
            guard case let .byte(byte) = element else { return nil }
            return byte
        }, as: UTF8.self)
    }
}

/// Reads and changes the computer's Wi-Fi through NetworkManager.
public actor WiFiControl {

    public let connection: DBusConnection

    public let service: DBusBusName

    public init(connection: DBusConnection, service: DBusBusName = ShellDBus.networkManagerName) {
        self.connection = connection
        self.service = service
    }

    // MARK: Reading

    /// Wi-Fi as it is now. Without NetworkManager, or a Wi-Fi device, there
    /// is none.
    public func read() async -> WiFiState {
        var state = WiFiState()
        guard let manager = try? await connection.getAllProperties(
            destination: service,
            path: ShellDBus.networkManagerPath,
            interface: ShellDBus.networkManagerInterface
        ) else {
            return state
        }
        if case let .boolean(enabled)? = manager["WirelessEnabled"] {
            state.isEnabled = enabled
        }
        if case let .boolean(hardware)? = manager["WirelessHardwareEnabled"], !hardware {
            state.isEnabled = false
        }
        var accessPoints: [WiFiState.AccessPoint] = []
        for device in Self.paths(manager["Devices"]) {
            // 2 is Wi-Fi.
            guard let properties = try? await connection.getAllProperties(
                destination: service,
                path: device,
                interface: ShellDBus.networkDeviceInterface
            ), case let .uint32(type)? = properties["DeviceType"], type == 2 else { continue }
            state.hasDevice = true
            guard state.isEnabled, let wireless = try? await connection.getAllProperties(
                destination: service,
                path: device,
                interface: ShellDBus.networkWirelessInterface
            ) else { continue }
            let active = NetworkState.object(wireless, "ActiveAccessPoint")
            for path in Self.paths(wireless["AccessPoints"]) {
                guard let properties = try? await connection.getAllProperties(
                    destination: service,
                    path: path,
                    interface: ShellDBus.networkAccessPointInterface
                ) else { continue }
                accessPoints.append(.init(path: path, device: device, properties: properties, isActive: path == active))
            }
        }
        if !accessPoints.isEmpty {
            state.networks = WiFiState.networks(from: accessPoints, saved: await savedConnections())
        }
        return state
    }

    /// The saved Wi-Fi connections, by their networks' names.
    private func savedConnections() async -> [String: DBusObjectPath] {
        guard let reply = try? await connection.callMethod(
            destination: service,
            path: ShellDBus.networkSettingsPath,
            interface: ShellDBus.networkSettingsInterface,
            method: DBusMember(rawValue: "ListConnections")!
        ) else { return [:] }
        var saved: [String: DBusObjectPath] = [:]
        for path in Self.paths(reply.first) {
            guard let settings = try? await connection.callMethod(
                destination: service,
                path: path,
                interface: ShellDBus.networkSavedConnectionInterface,
                method: DBusMember(rawValue: "GetSettings")!
            ), let ssid = Self.savedSSID(settings.first), !ssid.isEmpty else { continue }
            saved[ssid] = saved[ssid] ?? path
        }
        return saved
    }

    /// The network a saved connection is for, from its settings,
    /// `a{sa{sv}}`; nil for one that isn't Wi-Fi.
    static func savedSSID(_ settings: DBusMessageArgument?) -> String? {
        guard case let .dictionary(groups)? = settings else { return nil }
        for group in groups where group.key.stringValue == "802-11-wireless" {
            guard case let .dictionary(values) = group.value else { continue }
            for value in values where value.key.stringValue == "ssid" {
                var bytes = value.value
                if case let .variant(variant) = bytes {
                    bytes = variant.element
                }
                return WiFiState.ssid(bytes)
            }
        }
        return nil
    }

    static func paths(_ argument: DBusMessageArgument?) -> [DBusObjectPath] {
        guard case let .array(array)? = argument else { return [] }
        return array.compactMap { element in
            guard case let .objectPath(path) = element else { return nil }
            return path
        }
    }

    // MARK: Changing

    /// Turns Wi-Fi on or off.
    public func setEnabled(_ isEnabled: Bool) async throws {
        try await connection.setProperty(
            destination: service,
            path: ShellDBus.networkManagerPath,
            interface: ShellDBus.networkManagerInterface,
            name: "WirelessEnabled",
            value: .boolean(isEnabled)
        )
    }

    /// Has every Wi-Fi device look for networks again. NetworkManager
    /// refuses when it has only just looked, which is fine.
    public func scan() async {
        guard let manager = try? await connection.getAllProperties(
            destination: service,
            path: ShellDBus.networkManagerPath,
            interface: ShellDBus.networkManagerInterface
        ), let options = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, []) else { return }
        for device in Self.paths(manager["Devices"]) {
            _ = try? await connection.callMethod(
                destination: service,
                path: device,
                interface: ShellDBus.networkWirelessInterface,
                method: DBusMember(rawValue: "RequestScan")!,
                arguments: [.dictionary(options)]
            )
        }
    }

    /// Joins a network: with its saved connection, or a new one that
    /// NetworkManager fills in from the access point and saves.
    ///
    /// - Parameter password: For a network that needs one that isn't saved.
    public func join(_ network: WiFiNetwork, password: String? = nil) async throws {
        if let saved = network.saved {
            try await connection.callMethod(
                destination: service,
                path: ShellDBus.networkManagerPath,
                interface: ShellDBus.networkManagerInterface,
                method: DBusMember(rawValue: "ActivateConnection")!,
                arguments: [.objectPath(saved), .objectPath(network.device), .objectPath(network.accessPoint)]
            )
            return
        }
        try await connection.callMethod(
            destination: service,
            path: ShellDBus.networkManagerPath,
            interface: ShellDBus.networkManagerInterface,
            method: DBusMember(rawValue: "AddAndActivateConnection")!,
            arguments: [
                try Self.newConnection(for: network, password: password),
                .objectPath(network.device),
                .objectPath(network.accessPoint),
            ]
        )
    }

    /// What a new connection says of itself, `a{sa{sv}}`: only the
    /// password and its kind, since NetworkManager has the rest from the
    /// access point.
    static func newConnection(for network: WiFiNetwork, password: String?) throws -> DBusMessageArgument {
        guard let groupType = DBusSignature.DictionaryType(key: .string, value: .variant) else {
            throw DBusProtocolError.invalidValue("Could not make the a{sv} type")
        }
        var groups: [DBusMessageArgument.Dictionary.Entry] = []
        if let password, network.security == .password || network.security == .sae {
            let security = [
                DBusMessageArgument.Dictionary.Entry(
                    key: .string("key-mgmt"),
                    value: .variant(.init(.string(network.security == .sae ? "sae" : "wpa-psk")))
                ),
                DBusMessageArgument.Dictionary.Entry(key: .string("psk"), value: .variant(.init(.string(password)))),
            ]
            guard let group = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, security) else {
                throw DBusProtocolError.invalidValue("Could not build the network's security")
            }
            groups.append(.init(key: .string("802-11-wireless-security"), value: .dictionary(group)))
        }
        guard let settings = DBusMessageArgument.Dictionary(keyType: .string, valueType: .dictionary(groupType), groups) else {
            throw DBusProtocolError.invalidValue("Could not build the connection")
        }
        return .dictionary(settings)
    }
}
