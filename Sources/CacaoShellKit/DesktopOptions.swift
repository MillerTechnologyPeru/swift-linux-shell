//
//  DesktopOptions.swift
//  CacaoShellKit
//

import DBus
import Foundation

/// A setting of the desktop's with a name, a type and a default, kept by
/// the settings service and followed by whatever acts on it. Those GNOME
/// has are under GNOME's name for them, which GTK apps read too.
public struct DesktopOption<Value: DesktopOptionValue>: Sendable {

    public let namespace: String

    public let key: String

    public let defaultValue: Value

    public init(_ namespace: String, _ key: String, default defaultValue: Value) {
        self.namespace = namespace
        self.key = key
        self.defaultValue = defaultValue
    }
}

/// What an option's value is read as, and sent as.
public protocol DesktopOptionValue: Sendable {

    /// `nil` for a value of another type, or one this can't be.
    init?(_ value: PortalValue)

    var portalValue: PortalValue { get }
}

/// The options that were changed. Those that weren't have their default,
/// so one that changes later reaches everyone who left it alone.
public struct DesktopOptions: Equatable, Hashable, Sendable {

    private var values: [String: [String: PortalValue]] = [:]

    public init() { }

    public subscript<Value>(option: DesktopOption<Value>) -> Value {
        get {
            values[option.namespace]?[option.key].flatMap(Value.init) ?? option.defaultValue
        }
        set {
            store(newValue.portalValue, namespace: option.namespace, key: option.key, default: option.defaultValue.portalValue)
        }
    }

    private mutating func store(_ value: PortalValue, namespace: String, key: String, default defaultValue: PortalValue) {
        values[namespace, default: [:]][key] = value == defaultValue ? nil : value
        if values[namespace]?.isEmpty == true {
            values[namespace] = nil
        }
    }

    /// Every option with its value, as the portal serves them.
    public var portalValues: [String: [String: PortalValue]] {
        var all: [String: [String: PortalValue]] = [:]
        for option in Self.all {
            all[option.namespace, default: [:]][option.key] = values[option.namespace]?[option.key] ?? option.defaultValue
        }
        return all
    }

    /// Takes a key's value. Returns false, and changes nothing, for a key
    /// that isn't an option's or a value it can't have.
    @discardableResult
    public mutating func take(_ value: PortalValue, namespace: String, key: String) -> Bool {
        guard let option = Self.all.first(where: { $0.namespace == namespace && $0.key == key }), option.accepts(value) else {
            return false
        }
        store(value, namespace: namespace, key: key, default: option.defaultValue)
        return true
    }

    /// An option whatever its type.
    struct AnyOption: Sendable {

        let namespace: String
        let key: String
        let defaultValue: PortalValue
        let accepts: @Sendable (PortalValue) -> Bool

        init<Value>(_ option: DesktopOption<Value>) {
            namespace = option.namespace
            key = option.key
            defaultValue = option.defaultValue.portalValue
            accepts = { Value($0) != nil }
        }
    }
}

// MARK: - The options

public extension DesktopOption<Bool> {

    /// Whether apps and notifications make a sound.
    static let eventSounds = DesktopOption("org.gnome.desktop.sound", "event-sounds", default: true)

    /// Whether the volume goes past full, to half as much again.
    static let louderThanFull = DesktopOption("org.gnome.desktop.sound", "allow-volume-above-100-percent", default: false)

    /// Whether the screens are warmer in the evening.
    static let nightLight = DesktopOption(NightLight.namespace, "night-light-enabled", default: false)

    /// Whether that's from sunset to sunrise, in place of between two times.
    static let nightLightFollowsSun = DesktopOption(NightLight.namespace, "night-light-schedule-automatic", default: true)
}

public extension DesktopOption<UInt32> {

    /// How warm Night Light is, in kelvin.
    static let nightLightTemperature = DesktopOption(NightLight.namespace, "night-light-temperature", default: 2700)
}

public extension DesktopOption<Double> {

    /// When Night Light starts and ends by itself, in hours since midnight.
    static let nightLightStart = DesktopOption(NightLight.namespace, "night-light-schedule-from", default: 20)

    static let nightLightEnd = DesktopOption(NightLight.namespace, "night-light-schedule-to", default: 6)
}

public extension DesktopOption<AlertSound> {

    /// The sound a notification makes.
    static let alertSound = DesktopOption("org.pureswift.cacao.sound", "alert", default: .chime)
}

extension DesktopOptions {

    static let all: [AnyOption] = [
        AnyOption(.eventSounds), AnyOption(.louderThanFull), AnyOption(.alertSound),
        AnyOption(.nightLight), AnyOption(.nightLightFollowsSun), AnyOption(.nightLightTemperature),
        AnyOption(.nightLightStart), AnyOption(.nightLightEnd),
    ]
}

/// The sounds an alert can have. They're made as they're played, so there
/// are no files.
public enum AlertSound: String, CaseIterable, Sendable, DesktopOptionValue {
    case chime
    case drop
    case click
    case hum
}

// MARK: - Following

public extension DesktopOptions {

    /// Follows the options of some namespaces, from the settings portal: as
    /// they are, then again each time one changes. The stream ends when the
    /// connection to the session bus does.
    static func follow(_ namespaces: String...) -> AsyncStream<DesktopOptions> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                guard let connection = try? await DBusConnection.connect(to: .session) else { return }
                // Heard from before the first read, so no change is missed.
                let changes = try? await connection.signals(
                    interface: ShellDBus.portalSettingsInterface,
                    member: DBusMember(rawValue: "SettingChanged")!,
                    path: ShellDBus.portalPath
                )
                var options = DesktopOptions()
                let reply = try? await connection.callMethod(
                    destination: ShellDBus.portalName,
                    path: ShellDBus.portalPath,
                    interface: ShellDBus.portalSettingsInterface,
                    method: DBusMember(rawValue: "ReadAll")!,
                    arguments: [.array(DBusMessageArgument.Array(type: .string, namespaces.map { .string($0) })!)]
                )
                if case let .dictionary(served)? = reply?.first {
                    for entry in served {
                        guard let namespace = entry.key.stringValue, case let .dictionary(keys) = entry.value else { continue }
                        for entry in keys {
                            guard let key = entry.key.stringValue, let value = PortalValue(entry.value) else { continue }
                            options.take(value, namespace: namespace, key: key)
                        }
                    }
                }
                continuation.yield(options)
                guard let changes else { return }
                for await message in changes {
                    guard message.arguments.count == 3,
                          case let .string(namespace) = message.arguments[0], namespaces.contains(namespace),
                          case let .string(key) = message.arguments[1],
                          let value = PortalValue(message.arguments[2]),
                          options.take(value, namespace: namespace, key: key)
                    else { continue }
                    continuation.yield(options)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Saving

extension DesktopOptions: Codable {

    private struct Key: CodingKey {

        let stringValue: String

        var intValue: Int? { nil }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            return nil
        }
    }

    /// Reads each option as the type it has. One that isn't an option any
    /// more, or isn't of that type, is left out.
    public init(from decoder: any Decoder) throws {
        let namespaces = try decoder.container(keyedBy: Key.self)
        for option in Self.all {
            guard let keys = try? namespaces.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: option.namespace)) else { continue }
            let key = Key(stringValue: option.key)
            let value: PortalValue? = switch option.defaultValue {
            case .bool: (try? keys.decode(Bool.self, forKey: key)).map { .bool($0) }
            case .uint32: (try? keys.decode(UInt32.self, forKey: key)).map { .uint32($0) }
            case .int32: (try? keys.decode(Int32.self, forKey: key)).map { .int32($0) }
            case .double: (try? keys.decode(Double.self, forKey: key)).map { .double($0) }
            case .string: (try? keys.decode(String.self, forKey: key)).map { .string($0) }
            case .strings: (try? keys.decode([String].self, forKey: key)).map { .strings($0) }
            case .color, .stringPairs, .stringTriples: nil
            }
            if let value {
                take(value, namespace: option.namespace, key: option.key)
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var namespaces = encoder.container(keyedBy: Key.self)
        for (namespace, values) in values {
            var keys = namespaces.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: namespace))
            for (name, value) in values {
                let key = Key(stringValue: name)
                switch value {
                case let .bool(value): try keys.encode(value, forKey: key)
                case let .uint32(value): try keys.encode(value, forKey: key)
                case let .int32(value): try keys.encode(value, forKey: key)
                case let .double(value): try keys.encode(value, forKey: key)
                case let .string(value): try keys.encode(value, forKey: key)
                case let .strings(value): try keys.encode(value, forKey: key)
                // No option has these.
                case .color, .stringPairs, .stringTriples: break
                }
            }
        }
    }
}

// MARK: - Values

extension Bool: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .bool(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .bool(self) }
}

extension UInt32: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .uint32(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .uint32(self) }
}

extension Int32: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .int32(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .int32(self) }
}

extension Double: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .double(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .double(self) }
}

extension String: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .string(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .string(self) }
}

extension [String]: DesktopOptionValue {

    public init?(_ value: PortalValue) {
        guard case let .strings(value) = value else { return nil }
        self = value
    }

    public var portalValue: PortalValue { .strings(self) }
}

public extension DesktopOptionValue where Self: RawRepresentable, RawValue == String {

    init?(_ value: PortalValue) {
        guard case let .string(value) = value else { return nil }
        self.init(rawValue: value)
    }

    var portalValue: PortalValue { .string(rawValue) }
}
