//
//  SystemStatus.swift
//  CacaoMenuBar
//
//  The menu bar's own status views: the battery and the network, read from
//  UPower and NetworkManager on the system bus.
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

    /// Kept, because each follows its service only while it lives.
    private var batteryProperties: ObjectProperties?

    private var networkMonitor: NetworkMonitor?

    private var following: [Task<Void, Never>] = []

    private init() {
        Task { await run() }
    }

    private func run() async {
        let connection: DBusConnection
        do {
            connection = try await DBusConnection.connect(to: .system)
        } catch {
            print("[CacaoMenuBar] No system bus, so no battery or network status: \(error)")
            return
        }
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
                    self?.battery = BatteryState(properties: properties ?? [:])
                }
            })
        } catch {
            print("[CacaoMenuBar] The battery can't be followed: \(error)")
        }
        do {
            let network = NetworkMonitor(connection: connection)
            let updates = try await network.start()
            networkMonitor = network
            following.append(Task { [weak self] in
                for await state in updates {
                    self?.network = state
                }
            })
        } catch {
            print("[CacaoMenuBar] The network can't be followed: \(error)")
        }
    }
}

/// The battery's level, with a bolt while the power adapter is in. Its menu
/// has the percentage, the power source, and the time left. A computer with
/// no battery shows nothing.
struct BatteryStatus: View {

    @ObservedObject var status = SystemStatus.shared

    var body: some View {
        let battery = status.battery
        if battery.isPresent {
            Menu {
                StatusLine(battery.title)
                StatusLine(battery.sourceTitle)
                if let time = battery.timeTitle {
                    StatusLine(time)
                }
            } label: {
                HStack(spacing: 2) {
                    if battery.isOnPowerAdapter {
                        Image(systemName: "bolt")
                    }
                    Image(systemName: battery.symbolName)
                }
            }
            .menuStyle(.borderlessButton)
        }
    }
}

/// How the computer reaches the network: Wi-Fi, a cable, or not at all. Its
/// menu has the network's name and what's wrong with it, if anything.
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
            } label: {
                Image(systemName: network.symbolName)
            }
            .menuStyle(.borderlessButton)
        }
    }
}

/// A line of a status menu that says something and does nothing.
private struct StatusLine: View {

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button(text) { }
            .disabled(true)
    }
}
