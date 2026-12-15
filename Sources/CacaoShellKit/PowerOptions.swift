//
//  PowerOptions.swift
//  CacaoShellKit
//

/// What the computer does by itself with its power.
public enum PowerOptions {

    /// GNOME's name for the settings of it.
    public static let namespace = "org.gnome.settings-daemon.plugins.power"

    /// How empty a battery is when it's low, in percent.
    public static let lowBattery = 20.0

    /// Whether the computer is to be in Low Power for its battery's sake.
    public static func savesPower(for battery: BatteryState, options: DesktopOptions) -> Bool {
        options[.savesPowerOnLowBattery] && battery.isPresent && !battery.isOnPowerAdapter
            && battery.percentage <= lowBattery
    }
}

/// What a computer left unused does in the end.
public enum IdleAction: String, CaseIterable, Sendable, DesktopOptionValue {
    case nothing
    case suspend
}

/// What the power button does.
public enum PowerButtonAction: String, CaseIterable, Sendable, DesktopOptionValue {
    case nothing
    case suspend
    /// It asks, with Shut Down the first choice.
    case interactive
}

/// What happens as the computer is left unused, and after how many seconds
/// of it.
public struct IdleSchedule: Equatable, Sendable {

    public enum Step: Equatable, Sendable {
        case dim
        case screensOff
        case sleep
    }

    /// In the order they come.
    public private(set) var steps: [(after: UInt32, step: Step)] = []

    /// - Parameter screenOffDelay: 0 for screens that stay on.
    public init(options: DesktopOptions = DesktopOptions(), screenOffDelay: UInt32 = 0, isOnBattery: Bool = false) {
        if screenOffDelay > 0 {
            // For the last fifth of the time, and no more than half a
            // minute, so there's time to say one is there.
            let dimmed = min(screenOffDelay / 5, 30)
            if options[.dimsWhenIdle], dimmed > 0 {
                steps.append((screenOffDelay - dimmed, .dim))
            }
            steps.append((screenOffDelay, .screensOff))
        }
        let action = options[isOnBattery ? .idleActionOnBattery : .idleActionOnPower]
        let delay = options[isOnBattery ? .sleepDelayOnBattery : .sleepDelayOnPower]
        if action == .suspend, delay > 0 {
            steps.append((UInt32(delay), .sleep))
            // Asleep, the screens are off, so what came after is never.
            steps = steps.filter { $0.after <= UInt32(delay) }.sorted { $0.after < $1.after }
        }
    }

    public static func == (a: IdleSchedule, b: IdleSchedule) -> Bool {
        a.steps.elementsEqual(b.steps) { $0.after == $1.after && $0.step == $1.step }
    }
}
