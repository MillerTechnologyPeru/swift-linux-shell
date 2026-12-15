//
//  PowerKeeper.swift
//  CacaoMenuBar
//
//  What the desktop does about the computer's power besides showing it:
//  the power button and the keys for brightness, locking before the
//  computer sleeps, and Low Power for a low battery.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// Does what the settings say with the computer's power.
///
/// logind turns the computer off at the power button unless it's asked to
/// leave the button alone, which it is while this runs. In a virtual
/// machine it isn't: the button there is the host asking for the computer
/// to be shut down, with no one to answer a question.
@MainActor
final class PowerKeeper {

    static let shared = PowerKeeper()

    private var options = DesktopOptions()

    private var system: DBusConnection?

    private var battery = BatteryState()

    /// What's held open to have logind wait for the lock screen before it
    /// sleeps.
    private var sleepDelay: Int32?

    /// When the computer woke: the power button that woke it is told of
    /// afterwards, and isn't for sleeping again.
    private var lastWake = Date.distantPast

    /// What power-profiles-daemon gave for being held in Low Power.
    private var powerSaverHold: UInt32?

    private var isChangingHold = false

    private init() { }

    /// Starts, once, as the menu bar appears.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        Task {
            for await options in DesktopOptions.follow(PowerOptions.namespace) {
                self.options = options
                await updatePowerSaver()
            }
        }
        Task { await connect() }
    }

    private var isStarted = false

    private func connect() async {
        guard let system = try? await DBusConnection.connect(to: .system) else { return }
        self.system = system
        let sleeps = try? await system.signals(
            interface: ShellDBus.loginManagerInterface,
            member: DBusMember(rawValue: "PrepareForSleep")!,
            path: ShellDBus.loginManagerPath
        )
        sleepDelay = await inhibit("sleep", "The screen locks first", mode: "delay")
        if await isVirtualMachine() {
            print("[CacaoMenuBar] A virtual machine, whose power button is logind's")
        } else {
            // For as long as the menu bar runs.
            _ = await inhibit("handle-power-key", "The desktop's settings say what it does", mode: "block")
        }
        guard let sleeps else { return }
        for await message in sleeps {
            guard case let .boolean(isGoing)? = message.arguments.first else { continue }
            if isGoing {
                await lockBeforeSleep()
            } else {
                lastWake = Date()
                if sleepDelay == nil {
                    sleepDelay = await inhibit("sleep", "The screen locks first", mode: "delay")
                }
            }
        }
    }

    private func isVirtualMachine() async -> Bool {
        let chassis = try? await system?.getProperty(
            destination: DBusBusName(rawValue: "org.freedesktop.hostname1")!,
            path: DBusObjectPath(rawValue: "/org/freedesktop/hostname1")!,
            interface: DBusInterface(rawValue: "org.freedesktop.hostname1")!,
            name: "Chassis"
        )
        return chassis?.stringValue == "vm"
    }

    /// Has logind leave something alone, or wait with it, for as long as
    /// the descriptor it gives is open.
    private func inhibit(_ what: String, _ why: String, mode: String) async -> Int32? {
        do {
            let reply = try await system?.callMethod(
                destination: ShellDBus.loginName,
                path: ShellDBus.loginManagerPath,
                interface: ShellDBus.loginManagerInterface,
                method: DBusMember(rawValue: "Inhibit")!,
                arguments: [.string(what), .string("Cacao"), .string(why), .string(mode)]
            )
            guard case let .fileDescriptor(descriptor)? = reply?.first else { return nil }
            return descriptor.rawValue
        } catch {
            print("[CacaoMenuBar] logind can't be asked about \(what): \(error)")
            return nil
        }
    }

    // MARK: Sleeping

    /// However the computer came to sleep, as by its lid: the lock screen
    /// has a moment to cover the screens, and then logind goes on.
    private func lockBeforeSleep() async {
        if SystemActions.shared.lockScreen() {
            try? await Task.sleep(for: .milliseconds(1500))
        }
        if let sleepDelay {
            close(sleepDelay)
            self.sleepDelay = nil
        }
    }

    // MARK: Keys

    func pressPowerButton() {
        // With the lock screen over everything there's no dialog to see.
        switch options[.powerButton] {
        case .nothing:
            break
        case .interactive where !SystemActions.shared.isLocked:
            SystemActions.shared.openWindow?(value: SessionAction.shutDown)
        case .suspend, .interactive:
            sleep()
        }
    }

    /// Goes to sleep, unless the computer has just woken.
    func sleep() {
        guard Date().timeIntervalSince(lastWake) > 3 else { return }
        SystemActions.shared.sleep()
    }

    /// Makes the screen or the keyboard's light a step brighter or dimmer.
    func step(_ light: Backlight?, up: Bool) {
        guard let light else { return }
        let brightness = light.stepped(up: up)
        set(light, to: brightness)
        LevelDisplay.shared.show(light, brightness: brightness)
    }

    /// Turns the keyboard's light on or off.
    func toggleKeyboardLight() {
        guard let light = Backlight.keyboard() else { return }
        let brightness = light.brightness > 0 ? 0 : light.maximum
        set(light, to: brightness)
        LevelDisplay.shared.show(light, brightness: brightness)
    }

    func set(_ light: Backlight, to brightness: UInt32) {
        guard let system, brightness != light.brightness else { return }
        Task {
            do {
                try await light.set(brightness, on: system)
            } catch {
                print("[CacaoMenuBar] The brightness of \(light.name) didn't change: \(error)")
            }
        }
    }

    // MARK: Saving power

    func batteryChanged(_ battery: BatteryState) {
        self.battery = battery
        Task { await updatePowerSaver() }
    }

    /// Holds the computer in Low Power while its battery is low. A mode
    /// chosen meanwhile ends that, as the daemon has it.
    private func updatePowerSaver() async {
        let saves = PowerOptions.savesPower(for: battery, options: options)
        guard let system, !isChangingHold, saves != (powerSaverHold != nil) else { return }
        isChangingHold = true
        if saves {
            let reply = try? await system.callMethod(
                destination: ShellDBus.powerProfilesName,
                path: ShellDBus.powerProfilesPath,
                interface: ShellDBus.powerProfilesInterface,
                method: DBusMember(rawValue: "HoldProfile")!,
                arguments: [.string("power-saver"), .string("The battery is low"), .string("org.pureswift.Cacao.MenuBar")]
            )
            // Without the daemon it isn't asked again until something
            // changes.
            if case let .uint32(cookie)? = reply?.first {
                powerSaverHold = cookie
                print("[CacaoMenuBar] The battery is low, so the computer is in Low Power")
            }
        } else if let cookie = powerSaverHold {
            powerSaverHold = nil
            _ = try? await system.callMethod(
                destination: ShellDBus.powerProfilesName,
                path: ShellDBus.powerProfilesPath,
                interface: ShellDBus.powerProfilesInterface,
                method: DBusMember(rawValue: "ReleaseProfile")!,
                arguments: [.uint32(cookie)]
            )
        }
        isChangingHold = false
    }
}
