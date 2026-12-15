//
//  SystemStatus.swift
//  CacaoMenuBar
//
//  The menu bar's own status views: the battery with the power mode, and
//  the network, read from UPower, power-profiles-daemon and NetworkManager
//  on the system bus.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The battery and the network, as the system's services describe them.
///
/// Without a system bus, or without UPower or NetworkManager on it, the
/// computer has no battery and no network to show, and the views are empty.
@MainActor
final class SystemStatus: ObservableObject {

    static let shared = SystemStatus()

    @Published private(set) var battery = BatteryState()

    @Published private(set) var network = NetworkState()

    @Published private(set) var powerModes = PowerModes()

    /// Whether the menu bar says how full the battery is.
    @Published private(set) var showsBatteryPercentage = false

    private var connection: DBusConnection?

    /// Kept, because each follows its service only while it lives.
    private var batteryProperties: ObjectProperties?

    private var powerProperties: ObjectProperties?

    private var networkMonitor: NetworkMonitor?

    private var following: [Task<Void, Never>] = []

    private init() {
        Task { await run() }
        Task {
            for await options in DesktopOptions.follow("org.gnome.desktop.interface") {
                showsBatteryPercentage = options[.showsBatteryPercentage]
            }
        }
    }

    /// Puts the computer in another power mode. The mode shown changes
    /// when the daemon says it has.
    func select(_ mode: PowerModes.Mode) {
        guard let connection, mode != powerModes.active else { return }
        Task {
            do {
                try await connection.setProperty(
                    destination: ShellDBus.powerProfilesName,
                    path: ShellDBus.powerProfilesPath,
                    interface: ShellDBus.powerProfilesInterface,
                    name: "ActiveProfile",
                    value: .string(mode.rawValue)
                )
            } catch {
                print("[CacaoMenuBar] The power mode didn't change: \(error)")
            }
        }
    }

    private func run() async {
        let connection: DBusConnection
        do {
            connection = try await DBusConnection.connect(to: .system)
        } catch {
            print("[CacaoMenuBar] No system bus, so no battery or network status: \(error)")
            return
        }
        self.connection = connection
        do {
            let battery = ObjectProperties(
                connection: connection,
                service: ShellDBus.upowerName,
                path: ShellDBus.upowerDisplayDevicePath,
                interface: ShellDBus.upowerDeviceInterface
            )
            let updates = try await battery.start()
            batteryProperties = battery
            following.append(Task { [weak self] in
                for await properties in updates {
                    let battery = BatteryState(properties: properties ?? [:])
                    self?.battery = battery
                    PowerKeeper.shared.batteryChanged(battery)
                }
            })
        } catch {
            print("[CacaoMenuBar] The battery can't be followed: \(error)")
        }
        do {
            let power = ObjectProperties(
                connection: connection,
                service: ShellDBus.powerProfilesName,
                path: ShellDBus.powerProfilesPath,
                interface: ShellDBus.powerProfilesInterface
            )
            let updates = try await power.start()
            powerProperties = power
            following.append(Task { [weak self] in
                for await properties in updates {
                    self?.powerModes = PowerModes(properties: properties ?? [:])
                }
            })
        } catch {
            print("[CacaoMenuBar] The power mode can't be followed: \(error)")
        }
        do {
            let network = NetworkMonitor(connection: connection)
            let updates = try await network.start()
            networkMonitor = network
            following.append(Task { [weak self] in
                for await state in updates {
                    self?.network = state
                    // Wi-Fi's networks change with the connection.
                    await WiFi.shared.refresh()
                }
            })
        } catch {
            print("[CacaoMenuBar] The network can't be followed: \(error)")
        }
    }
}

/// The battery's level, with a bolt while the power adapter is in. Its menu
/// has the percentage, the power source and the time left, and then the
/// power modes, where the computer has a choice of them. A computer with
/// no battery shows a bolt for the power modes alone, and nothing without
/// those either.
struct BatteryStatus: View {

    @ObservedObject var status = SystemStatus.shared

    var body: some View {
        let battery = status.battery
        let modes = status.powerModes
        if battery.isPresent || modes.hasChoice {
            Menu {
                if battery.isPresent {
                    StatusLine(battery.title)
                    StatusLine(battery.sourceTitle)
                    if let time = battery.timeTitle {
                        StatusLine(time)
                    }
                }
                if modes.hasChoice {
                    if battery.isPresent {
                        Divider()
                    }
                    StatusLine("Power Mode")
                    ForEach(modes.modes, id: \.self) { mode in
                        Button((mode == modes.active ? "✓ " : "    ") + mode.title) {
                            status.select(mode)
                        }
                    }
                    if let degraded = modes.degradedTitle {
                        StatusLine(degraded)
                    }
                }
            } label: {
                HStack(spacing: 2) {
                    if battery.isOnPowerAdapter || !battery.isPresent {
                        Image(systemName: "bolt")
                    }
                    if battery.isPresent {
                        Image(systemName: battery.symbolName)
                        if status.showsBatteryPercentage {
                            Text("\(Int(battery.percentage.rounded()))%")
                                .font(.system(size: 12))
                        }
                    }
                }
            }
            .menuStyle(.borderlessButton)
        }
    }
}

/// How the computer reaches the network: Wi-Fi, a cable, or not at all. Its
/// menu has the network's name and what's wrong with it, if anything, and
/// then Wi-Fi's switch and networks, where the computer has Wi-Fi.
/// Without NetworkManager it shows nothing.
struct NetworkStatus: View {

    @ObservedObject var status = SystemStatus.shared

    var body: some View {
        let network = status.network
        if network.isAvailable {
            Menu {
                StatusLine(network.title)
                if let detail = network.detail {
                    StatusLine(detail)
                }
                if let signal = network.signalTitle {
                    StatusLine(signal)
                }
                WiFiMenuItems()
            } label: {
                Image(systemName: network.symbolName)
            }
            .menuStyle(.borderlessButton)
        }
    }
}

/// A line of a status menu that says something and does nothing.
struct StatusLine: View {

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button(text) { }
            .disabled(true)
    }
}
