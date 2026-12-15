//
//  ControlCenter.swift
//  CacaoMenuBar
//
//  Control Center: the switches and sliders people reach for, in one panel
//  of the menu bar.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// What Control Center changes that nothing else in the menu bar follows:
/// Night Light, the light or dark look, and the screen's brightness.
@MainActor
final class ControlCenter: ObservableObject {

    static let shared = ControlCenter()

    @Published private(set) var isNightLightOn = false

    /// The built-in screen's light, or nil for a computer without one. Read
    /// as the panel opens, since keys and other programs change it too.
    @Published private(set) var screen: Backlight?

    private var connection: DBusConnection?

    private init() {
        Task {
            for await options in DesktopOptions.follow(NightLight.namespace) {
                isNightLightOn = options[.nightLight]
            }
        }
    }

    func refresh() {
        screen = Backlight.screen()
    }

    func setNightLight(_ isOn: Bool) {
        change { try await DesktopOption.nightLight.set(isOn, on: $0) }
    }

    func setDark(_ isDark: Bool) {
        let scheme: AppearanceSettings.ColorScheme = isDark ? .dark : .light
        change { connection in
            try await connection.callMethod(
                destination: ShellDBus.settingsName,
                path: ShellDBus.settingsPath,
                interface: ShellDBus.settingsInterface,
                method: DBusMember(rawValue: "Set")!,
                arguments: [
                    .string("org.freedesktop.appearance"), .string("color-scheme"),
                    PortalValue.uint32(scheme.rawValue).variant,
                ]
            )
        }
    }

    /// Makes the screen as bright as a slider says, from 0 to 1.
    func setBrightness(_ level: Double) {
        guard var light = screen else { return }
        let brightness = light.brightness(at: level)
        PowerKeeper.shared.set(light, to: brightness)
        light.brightness = brightness
        screen = light
    }

    private func change(_ body: @escaping @Sendable (DBusConnection) async throws -> Void) {
        Task {
            do {
                let connection: DBusConnection
                if let open = self.connection {
                    connection = open
                } else {
                    connection = try await DBusConnection.connect(to: .session)
                    self.connection = connection
                }
                try await body(connection)
            } catch {
                print("[CacaoMenuBar] The setting didn't change: \(error)")
            }
        }
    }
}

/// Control Center's button in the menu bar.
struct ControlCenterStatus: View {

    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .buttonStyle(.plain)
        .help("Control Center")
        .popover(isPresented: $isOpen) {
            ControlCenterPanel()
        }
    }
}

/// The panel. What the computer doesn't have isn't there.
struct ControlCenterPanel: View {

    static let width: CGFloat = 350

    @ObservedObject var control = ControlCenter.shared

    @ObservedObject var wifi = WiFi.shared

    @ObservedObject var bluetooth = Bluetooth.shared

    @ObservedObject var notifications = Notifications.shared

    @ObservedObject var volume = Volume.shared

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let switches = self.switches
            ForEach(Array(stride(from: 0, to: switches.count, by: 2)), id: \.self) { index in
                HStack(spacing: 10) {
                    ControlSwitch(item: switches[index])
                    if index + 1 < switches.count {
                        ControlSwitch(item: switches[index + 1])
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
            if bluetooth.state.isPowered, !bluetooth.state.devices.isEmpty {
                BluetoothDevices()
            }
            if let screen = control.screen {
                ControlSlider(
                    title: "Display", symbolName: "sun.max", limit: 1,
                    value: Binding { screen.level } set: { control.setBrightness($0) }
                )
            }
            if volume.state.isAvailable {
                ControlSlider(
                    title: "Sound", symbolName: volume.state.symbolName, limit: volume.state.limit,
                    value: Binding { volume.state.volume } set: { volume.setVolume($0) },
                    press: { volume.toggleMute() }
                )
            }
        }
        .frame(width: Self.width)
        .onAppear { control.refresh() }
    }

    private var switches: [ControlSwitch.Item] {
        var items: [ControlSwitch.Item] = []
        if wifi.state.hasDevice {
            let isOn = wifi.state.isEnabled
            let network = wifi.state.networks.first(where: \.isActive)?.ssid
            items.append(.init(
                title: "Wi-Fi", detail: isOn ? network ?? "Not Connected" : "Off",
                symbol: .system(isOn ? "wifi" : "wifi.slash"), isOn: isOn
            ) { wifi.setEnabled(!isOn) })
        }
        if bluetooth.state.adapter != nil {
            let isOn = bluetooth.state.isPowered
            let connected = bluetooth.state.devices.filter(\.isConnected)
            let detail = connected.count == 1 ? connected[0].name : connected.isEmpty ? "On" : "\(connected.count) Devices"
            items.append(.init(
                title: "Bluetooth", detail: isOn ? detail : "Off", symbol: .bluetooth, isOn: isOn
            ) { bluetooth.setPowered(!isOn) })
        }
        let isQuiet = notifications.rules.doNotDisturb
        items.append(.init(
            title: "Do Not Disturb", detail: isQuiet ? "On" : "Off", symbol: .system("moon"), isOn: isQuiet
        ) { notifications.setDoNotDisturb(!isQuiet) })
        // The panel looks as the desktop does.
        let isDark = colorScheme == .dark
        items.append(.init(
            title: "Dark Mode", detail: isDark ? "On" : "Off", symbol: .system("circle.lefthalf.filled"), isOn: isDark
        ) { control.setDark(!isDark) })
        // On, it warms the screens when it's time to.
        let isWarm = control.isNightLightOn
        items.append(.init(
            title: "Night Light", detail: isWarm ? "Scheduled" : "Off", symbol: .system("sun.horizon"), isOn: isWarm
        ) { control.setNightLight(!isWarm) })
        return items
    }
}

/// A switch of the panel: its symbol in a circle, filled while it's on, with
/// its name and what it's doing.
struct ControlSwitch: View {

    struct Item {

        enum Symbol {
            case system(String)
            case bluetooth
        }

        var title: String

        var detail: String

        var symbol: Symbol

        var isOn: Bool

        var press: @MainActor () -> Void
    }

    let item: Item

    var body: some View {
        Button {
            item.press()
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(item.isOn ? Color.accentColor : Color.primary.opacity(0.12))
                    symbol
                        .foregroundStyle(item.isOn ? Color.white : Color.primary)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(item.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background { ControlBackground() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var symbol: some View {
        switch item.symbol {
        case let .system(name):
            Image(systemName: name)
                .font(.system(size: 14))
        case .bluetooth:
            BluetoothMark()
                .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                .frame(width: 8, height: 13)
        }
    }
}

/// A slider of the panel, with its name. Pressing the symbol does something
/// where there's something to do, as muting the sound.
struct ControlSlider: View {

    let title: String

    let symbolName: String

    let limit: Double

    let value: Binding<Double>

    var press: (@MainActor () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 10) {
                if let press {
                    Button { press() } label: { symbol }
                        .buttonStyle(.plain)
                } else {
                    symbol
                }
                Slider(value: value, in: 0 ... limit)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ControlBackground() }
    }

    private var symbol: some View {
        Image(systemName: symbolName)
            .font(.system(size: 14))
            .frame(width: 20)
    }
}

/// The paired devices, to connect and let go.
private struct BluetoothDevices: View {

    @ObservedObject var bluetooth = Bluetooth.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(bluetooth.state.devices) { device in
                Button {
                    bluetooth.toggle(device)
                } label: {
                    HStack(spacing: 6) {
                        Text(device.title)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if bluetooth.busy.contains(device.id) {
                            Text(device.isConnected ? "Disconnecting…" : "Connecting…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else if device.isConnected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11))
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(bluetooth.busy.contains(device.id))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ControlBackground() }
    }
}

/// What each control of the panel is on.
private struct ControlBackground: View {

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.primary.opacity(0.06))
    }
}
