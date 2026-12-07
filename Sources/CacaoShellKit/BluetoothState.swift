//
//  BluetoothState.swift
//  CacaoShellKit
//

import DBus

/// A Bluetooth device the computer knows, as BlueZ describes it.
public struct BluetoothDevice: Identifiable, Equatable, Sendable {

    public var path: DBusObjectPath

    /// The name the user gave it, or its own, or its address.
    public var name: String

    public var isConnected: Bool

    /// What kind of device it is, as an icon name such as `input-mouse`,
    /// or empty.
    public var icon: String

    /// The charge of its battery, from 0 to 100, where it says.
    public var battery: UInt8?

    public var id: String { path.rawValue }

    public init(path: DBusObjectPath, name: String, isConnected: Bool = false, icon: String = "", battery: UInt8? = nil) {
        self.path = path
        self.name = name
        self.isConnected = isConnected
        self.icon = icon
        self.battery = battery
    }

    /// The device and what it's doing, for a menu.
    public var title: String {
        guard isConnected, let battery else { return name }
        return "\(name) (\(battery)%)"
    }
}

/// The computer's Bluetooth: whether it has any, whether it's on, and the
/// devices paired with it.
public struct BluetoothState: Equatable, Sendable {

    /// The first adapter, which is the one that's switched. Nil without
    /// BlueZ or an adapter.
    public var adapter: DBusObjectPath?

    public var isPowered = false

    /// The paired devices: the connected first, then by name.
    public var devices: [BluetoothDevice] = []

    public init() { }

    /// The objects one of BlueZ's has: interfaces to properties.
    public typealias Interfaces = [String: [String: DBusMessageArgument]]

    /// The state from BlueZ's objects, as its object manager lists them.
    public init(objects: [DBusObjectPath: Interfaces]) {
        let adapters = objects
            .filter { $0.value[ShellDBus.bluezAdapterInterface.rawValue] != nil }
            .keys
            .sorted { $0.rawValue < $1.rawValue }
        guard let adapter = adapters.first else { return }
        self.adapter = adapter
        if case let .boolean(powered)? = objects[adapter]?[ShellDBus.bluezAdapterInterface.rawValue]?["Powered"] {
            isPowered = powered
        }
        for (path, interfaces) in objects {
            guard let properties = interfaces[ShellDBus.bluezDeviceInterface.rawValue] else { continue }
            func flag(_ key: String) -> Bool {
                if case let .boolean(value)? = properties[key] { return value }
                return false
            }
            // Paired ones only: the rest are whatever was last in range.
            guard flag("Paired") else { continue }
            let names = ["Alias", "Name", "Address"].compactMap { properties[$0]?.stringValue }
            var device = BluetoothDevice(
                path: path,
                name: names.first { !$0.isEmpty } ?? "Device",
                isConnected: flag("Connected"),
                icon: properties["Icon"]?.stringValue ?? ""
            )
            if case let .byte(percentage)? = interfaces["org.bluez.Battery1"]?["Percentage"] {
                device.battery = min(percentage, 100)
            }
            devices.append(device)
        }
        devices.sort {
            if $0.isConnected != $1.isConnected {
                return $0.isConnected
            }
            if $0.name != $1.name {
                return $0.name.lowercased() < $1.name.lowercased()
            }
            return $0.path.rawValue < $1.path.rawValue
        }
    }

    /// `GetManagedObjects`'s reply as objects: `a{oa{sa{sv}}}`.
    public static func objects(_ argument: DBusMessageArgument?) -> [DBusObjectPath: Interfaces] {
        guard case let .dictionary(paths)? = argument else { return [:] }
        var objects: [DBusObjectPath: Interfaces] = [:]
        for entry in paths {
            guard case let .objectPath(path) = entry.key, case let .dictionary(interfaces) = entry.value else { continue }
            var found = Interfaces()
            for interface in interfaces {
                guard let name = interface.key.stringValue, case let .dictionary(properties) = interface.value else { continue }
                var values: [String: DBusMessageArgument] = [:]
                for property in properties {
                    guard let key = property.key.stringValue else { continue }
                    if case let .variant(variant) = property.value {
                        values[key] = variant.element
                    } else {
                        values[key] = property.value
                    }
                }
                found[name] = values
            }
            objects[path] = found
        }
        return objects
    }

    /// Whether any device is connected.
    public var hasConnection: Bool {
        devices.contains(where: \.isConnected)
    }

    public var title: String {
        isPowered ? "Bluetooth: On" : "Bluetooth: Off"
    }
}

/// Reads and changes the computer's Bluetooth through BlueZ.
public actor BluetoothControl {

    public let connection: DBusConnection

    public let service: DBusBusName

    public init(connection: DBusConnection, service: DBusBusName = ShellDBus.bluezName) {
        self.connection = connection
        self.service = service
    }

    /// Bluetooth as it is now. BlueZ isn't started for the question: where
    /// it isn't running there's no Bluetooth to show.
    public func read() async -> BluetoothState {
        guard (try? await connection.nameHasOwner(service)) == true,
              let reply = try? await connection.callMethod(
                  destination: service,
                  path: ShellDBus.bluezRootPath,
                  interface: ShellDBus.objectManagerInterface,
                  method: DBusMember(rawValue: "GetManagedObjects")!
              )
        else {
            return BluetoothState()
        }
        return BluetoothState(objects: BluetoothState.objects(reply.first))
    }

    /// Turns an adapter on or off.
    public func setPowered(_ isPowered: Bool, adapter: DBusObjectPath) async throws {
        try await connection.setProperty(
            destination: service,
            path: adapter,
            interface: ShellDBus.bluezAdapterInterface,
            name: "Powered",
            value: .boolean(isPowered)
        )
    }

    /// Connects a paired device, or lets it go. Connecting takes as long
    /// as the device does to answer, or to be given up on.
    public func setConnected(_ isConnected: Bool, device: DBusObjectPath) async throws {
        try await connection.callMethod(
            destination: service,
            path: device,
            interface: ShellDBus.bluezDeviceInterface,
            method: DBusMember(rawValue: isConnected ? "Connect" : "Disconnect")!,
            timeout: .seconds(45)
        )
    }
}
