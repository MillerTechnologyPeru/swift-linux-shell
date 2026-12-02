//
//  BatteryState.swift
//  CacaoShellKit
//

import DBus

/// The computer's battery, as UPower's display device describes it: one
/// battery made of every battery the computer has. A computer with none
/// has a display device that isn't present.
///
/// Follow it with `ObjectProperties` on `ShellDBus.upowerDisplayDevicePath`.
public struct BatteryState: Equatable, Sendable {

    /// UPower's `State` of a device.
    public enum Charge: UInt32, Equatable, Sendable {
        case unknown = 0
        case charging
        case discharging
        case empty
        case full
        case pendingCharge
        case pendingDischarge
    }

    /// Whether the computer has a battery.
    public var isPresent = false

    /// From 0 to 100.
    public var percentage: Double = 0

    public var charge = Charge.unknown

    /// UPower's estimates, or 0 when it has none.
    public var secondsToEmpty: Int64 = 0

    public var secondsToFull: Int64 = 0

    public init() { }

    /// The battery from the display device's properties.
    public init(properties: [String: DBusMessageArgument]) {
        var isPresent = false
        if case let .boolean(value)? = properties["IsPresent"] {
            isPresent = value
        }
        // 2 is a battery and 3 a UPS; the display device of a computer
        // with neither has type 0.
        var type: UInt32 = 0
        if case let .uint32(value)? = properties["Type"] {
            type = value
        }
        self.isPresent = isPresent && (type == 2 || type == 3)
        if case let .double(value)? = properties["Percentage"] {
            percentage = min(max(value, 0), 100)
        }
        if case let .uint32(value)? = properties["State"] {
            charge = Charge(rawValue: value) ?? .unknown
        }
        if case let .int64(value)? = properties["TimeToEmpty"] {
            secondsToEmpty = value
        }
        if case let .int64(value)? = properties["TimeToFull"] {
            secondsToFull = value
        }
    }

    /// Whether the computer runs from its power adapter.
    public var isOnPowerAdapter: Bool {
        switch charge {
        case .charging, .full, .pendingCharge: true
        case .unknown, .discharging, .empty, .pendingDischarge: false
        }
    }

    /// The symbol for the level, to the nearest quarter.
    public var symbolName: String {
        switch percentage {
        case 87.5...: "battery.100"
        case 62.5...: "battery.75"
        case 37.5...: "battery.50"
        case 12.5...: "battery.25"
        default: "battery.0"
        }
    }

    public var title: String {
        "Battery: \(Int(percentage.rounded()))%"
    }

    public var sourceTitle: String {
        isOnPowerAdapter ? "Power Source: Power Adapter" : "Power Source: Battery"
    }

    /// How long until the battery is empty or full, when UPower has an
    /// estimate.
    public var timeTitle: String? {
        switch charge {
        case .full:
            "Fully Charged"
        case .charging where secondsToFull > 0:
            "\(Self.duration(secondsToFull)) Until Full"
        case .discharging where secondsToEmpty > 0:
            "\(Self.duration(secondsToEmpty)) Remaining"
        default:
            nil
        }
    }

    /// Hours and minutes, as `2:05`.
    static func duration(_ seconds: Int64) -> String {
        let minutes = (seconds + 30) / 60
        let remainder = minutes % 60
        return "\(minutes / 60):\(remainder < 10 ? "0" : "")\(remainder)"
    }
}
