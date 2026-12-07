//
//  PowerModes.swift
//  CacaoShellKit
//

import DBus

/// How the computer trades speed for power, as power-profiles-daemon
/// describes it: the modes this computer has, and the one it's in.
///
/// Follow it with `ObjectProperties` on `ShellDBus.powerProfilesPath`, and
/// change it by setting `ActiveProfile` to a mode's `rawValue`.
public struct PowerModes: Equatable, Sendable {

    /// A mode, by the daemon's name for it.
    public enum Mode: String, Equatable, Sendable, CaseIterable {
        case powerSaver = "power-saver"
        case balanced
        case performance

        /// The mode in words.
        public var title: String {
            switch self {
            case .powerSaver: "Low Power"
            case .balanced: "Balanced"
            case .performance: "High Performance"
            }
        }
    }

    /// The modes this computer has, from the least power to the most. Empty
    /// without the daemon.
    public var modes: [Mode] = []

    public var active: Mode?

    /// Why the computer is slower than its mode says, such as
    /// `high-operating-temperature`, or empty.
    public var degraded = ""

    public init() { }

    /// The modes from the daemon's properties.
    public init(properties: [String: DBusMessageArgument]) {
        if case let .array(profiles)? = properties["Profiles"] {
            var found = Set<Mode>()
            for profile in profiles {
                guard case let .dictionary(entries) = profile else { continue }
                for entry in entries where entry.key.stringValue == "Profile" {
                    if let name = entry.value.stringValue, let mode = Mode(rawValue: name) {
                        found.insert(mode)
                    }
                }
            }
            modes = Mode.allCases.filter(found.contains)
        }
        if let name = properties["ActiveProfile"]?.stringValue {
            active = Mode(rawValue: name)
        }
        degraded = properties["PerformanceDegraded"]?.stringValue ?? ""
    }

    /// Whether there's a mode to choose.
    public var hasChoice: Bool {
        modes.count > 1
    }

    /// What holds the computer back, in words, when something does while
    /// it's asked for its best.
    public var degradedTitle: String? {
        guard active == .performance else { return nil }
        switch degraded {
        case "":
            return nil
        case "lap-detected":
            return "Slowed: On a Lap"
        case "high-operating-temperature":
            return "Slowed: Too Warm"
        default:
            return "Slowed"
        }
    }
}
