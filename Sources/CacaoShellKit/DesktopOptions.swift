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

    /// Whether notifications show banners; not, with Do Not Disturb.
    static let showsBanners = DesktopOption("org.gnome.desktop.notifications", "show-banners", default: true)

    /// Whether the lock screen has the notifications that came.
    static let notifiesOnLockScreen = DesktopOption("org.gnome.desktop.notifications", "show-in-lock-screen", default: true)

    /// Whether disks and cards are mounted as they're put in, and whether
    /// something is done about what's on them then.
    static let mountsMedia = DesktopOption("org.gnome.desktop.media-handling", "automount", default: true)

    static let neverAsksAboutMedia = DesktopOption("org.gnome.desktop.media-handling", "autorun-never", default: false)

    /// Whether the screens dim for a while before they turn off.
    static let dimsWhenIdle = DesktopOption(PowerOptions.namespace, "idle-dim", default: true)

    /// Whether a battery that's low puts the computer in Low Power.
    static let savesPowerOnLowBattery = DesktopOption(PowerOptions.namespace, "power-saver-profile-on-low-battery", default: true)

    /// Whether the menu bar says how full the battery is.
    static let showsBatteryPercentage = DesktopOption("org.gnome.desktop.interface", "show-battery-percentage", default: false)

    /// What the menu bar's clock has beside the time.
    static let clockShowsWeekday = DesktopOption("org.gnome.desktop.interface", "clock-show-weekday", default: true)

    static let clockShowsDate = DesktopOption("org.gnome.desktop.interface", "clock-show-date", default: true)

    static let clockShowsSeconds = DesktopOption("org.gnome.desktop.interface", "clock-show-seconds", default: false)

    /// Whether the pointer in the top left corner shows every window.
    static let hasHotCorner = DesktopOption("org.gnome.desktop.interface", "enable-hot-corners", default: false)

    /// Whether a window dragged to an edge of the screen fills that half of
    /// it, or all of it at the top.
    static let tilesAtEdges = DesktopOption("org.gnome.mutter", "edge-tiling", default: true)

    /// Whether spaces come as they're used, in place of a fixed number.
    static let spacesAreDynamic = DesktopOption("org.gnome.mutter", "dynamic-workspaces", default: false)

    /// Whether the dock is out of sight until the pointer is at the screen's
    /// edge, with its room the windows'.
    static let hidesDock = DesktopOption(DockLayout.namespace, "autohide", default: false)

    /// Whether the desktop is blurred behind the dock and the menu bar, with
    /// effects on. Off by default on PowerPC, whose GPUs are slow at it.
    static let blursBackground = DesktopOption("org.pureswift.cacao.effects", "blur", default: AppearanceSettings.defaultEffects)

    /// Whether Command-Tab has only the apps of the space shown.
    static let switchesWithinSpace = DesktopOption("org.gnome.shell.app-switcher", "current-workspace-only", default: false)
}

public extension DesktopOption<Int32> {

    /// Seconds without input until the computer sleeps, on its power adapter
    /// and on its battery.
    static let sleepDelayOnPower = DesktopOption(PowerOptions.namespace, "sleep-inactive-ac-timeout", default: 900)

    static let sleepDelayOnBattery = DesktopOption(PowerOptions.namespace, "sleep-inactive-battery-timeout", default: 900)

    /// How many spaces there are.
    static let spaceCount = DesktopOption("org.gnome.desktop.wm.preferences", "num-workspaces", default: 4)
}

public extension DesktopOption<IdleAction> {

    /// What's done then. A computer on its adapter may be working, or
    /// serving others, so it stays awake until it's told otherwise.
    static let idleActionOnPower = DesktopOption(PowerOptions.namespace, "sleep-inactive-ac-type", default: .nothing)

    static let idleActionOnBattery = DesktopOption(PowerOptions.namespace, "sleep-inactive-battery-type", default: .suspend)
}

public extension DesktopOption<PowerButtonAction> {

    /// What the computer's power button does.
    static let powerButton = DesktopOption(PowerOptions.namespace, "power-button-action", default: .interactive)
}

public extension DesktopOption<ClockFormat> {

    /// How the desktop and GTK apps count hours.
    static let clockFormat = DesktopOption("org.gnome.desktop.interface", "clock-format", default: .twelveHour)
}

public extension DesktopOption<String> {

    /// The user's language, and the region whose formats they use, as the C
    /// library's locales; empty for the system's. The session starts with
    /// them. GNOME keeps the language with the user's account, which not
    /// every system has a service for.
    static let language = DesktopOption("org.pureswift.cacao.locale", "language", default: "")

    static let region = DesktopOption(SessionLocale.regionNamespace, "region", default: "")

    /// The picture behind the desktop, as a `file` URI, and the one when
    /// it's dark; empty for the desktop's own.
    static let wallpaper = DesktopOption("org.gnome.desktop.background", "picture-uri", default: "")

    static let darkWallpaper = DesktopOption("org.gnome.desktop.background", "picture-uri-dark", default: "")

    /// How it fills the screen, by GNOME's names, and the color behind it.
    static let wallpaperPlacement = DesktopOption("org.gnome.desktop.background", "picture-options", default: "zoom")

    static let wallpaperColor = DesktopOption("org.gnome.desktop.background", "primary-color", default: "#023c88")
}

public extension DesktopOption<[String]> {

    /// The apps that notified, for Settings to list.
    static let notifyingApps = DesktopOption("org.gnome.desktop.notifications", "application-children", default: [])

    /// The apps each rule is for, by ID. GNOME keeps these under a path for
    /// each app, which the portal has no way to say.
    static let appsWithoutNotifications = DesktopOption("org.pureswift.cacao.notifications", "off", default: [])

    static let appsWithoutBanners = DesktopOption("org.pureswift.cacao.notifications", "without-banners", default: [])

    static let appsWithoutSounds = DesktopOption("org.pureswift.cacao.notifications", "without-sounds", default: [])

    static let appsOffLockScreen = DesktopOption("org.pureswift.cacao.notifications", "not-on-lock-screen", default: [])

    static let appsWithLockScreenDetails = DesktopOption("org.pureswift.cacao.notifications", "details-on-lock-screen", default: [])

    /// What's done with each kind of media, by its `x-content` type; one in
    /// none of them is asked about.
    static let mediaStartingApp = DesktopOption("org.gnome.desktop.media-handling", "autorun-x-content-start-app", default: [])

    static let mediaIgnored = DesktopOption("org.gnome.desktop.media-handling", "autorun-x-content-ignore", default: [])

    static let mediaOpeningFolder = DesktopOption("org.gnome.desktop.media-handling", "autorun-x-content-open-folder", default: [])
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
        AnyOption(.showsBanners), AnyOption(.notifiesOnLockScreen), AnyOption(.notifyingApps),
        AnyOption(.appsWithoutNotifications), AnyOption(.appsWithoutBanners), AnyOption(.appsWithoutSounds),
        AnyOption(.appsOffLockScreen), AnyOption(.appsWithLockScreenDetails),
        AnyOption(.mountsMedia), AnyOption(.neverAsksAboutMedia),
        AnyOption(.mediaStartingApp), AnyOption(.mediaIgnored), AnyOption(.mediaOpeningFolder),
        AnyOption(.dimsWhenIdle), AnyOption(.savesPowerOnLowBattery), AnyOption(.showsBatteryPercentage),
        AnyOption(.sleepDelayOnPower), AnyOption(.sleepDelayOnBattery),
        AnyOption(.idleActionOnPower), AnyOption(.idleActionOnBattery), AnyOption(.powerButton),
        AnyOption(.hasHotCorner), AnyOption(.tilesAtEdges), AnyOption(.spacesAreDynamic), AnyOption(.spaceCount),
        AnyOption(.switchesWithinSpace), AnyOption(.hidesDock), AnyOption(.blursBackground),
        AnyOption(.clockFormat), AnyOption(.clockShowsWeekday), AnyOption(.clockShowsDate), AnyOption(.clockShowsSeconds),
        AnyOption(.language), AnyOption(.region),
        AnyOption(.proxyMode), AnyOption(.proxyIgnoredHosts), AnyOption(.httpProxyHost), AnyOption(.httpProxyPort),
        AnyOption(.httpsProxyHost), AnyOption(.httpsProxyPort), AnyOption(.socksProxyHost), AnyOption(.socksProxyPort),
        AnyOption(.wallpaper), AnyOption(.darkWallpaper), AnyOption(.wallpaperPlacement), AnyOption(.wallpaperColor),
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
        follow(namespaces)
    }

    static func follow(_ namespaces: [String]) -> AsyncStream<DesktopOptions> {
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

// MARK: - Changing

public extension DesktopOption {

    /// Changes it for the whole desktop, through the settings service.
    func set(_ value: Value, on connection: DBusConnection) async throws {
        try await connection.callMethod(
            destination: ShellDBus.settingsName,
            path: ShellDBus.settingsPath,
            interface: ShellDBus.settingsInterface,
            method: DBusMember(rawValue: "Set")!,
            arguments: [.string(namespace), .string(key), value.portalValue.variant]
        )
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
