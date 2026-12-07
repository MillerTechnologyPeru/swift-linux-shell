//
//  BluetoothStatus.swift
//  CacaoMenuBar
//
//  The menu bar's Bluetooth view: a switch, and the paired devices to
//  connect and let go, through BlueZ on the system bus.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The computer's Bluetooth, read again every so often and after each
/// change.
@MainActor
final class Bluetooth: ObservableObject {

    static let shared = Bluetooth()

    @Published private(set) var state = BluetoothState()

    /// The devices being connected or let go, by their IDs.
    @Published private(set) var busy = Set<String>()

    private var control: BluetoothControl?

    private init() {
        Task { await run() }
    }

    private func run() async {
        guard let connection = try? await DBusConnection.connect(to: .system) else { return }
        control = BluetoothControl(connection: connection)
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    private func refresh() async {
        guard let control else { return }
        let state = await control.read()
        if state != self.state {
            self.state = state
        }
    }

    func setPowered(_ isPowered: Bool) {
        guard let control, let adapter = state.adapter else { return }
        Task {
            do {
                try await control.setPowered(isPowered, adapter: adapter)
            } catch {
                print("[CacaoMenuBar] Bluetooth didn't turn \(isPowered ? "on" : "off"): \(error)")
            }
            await refresh()
            // Devices come back a moment after it's on.
            try? await Task.sleep(for: .seconds(2))
            await refresh()
        }
    }

    /// Connects a device that isn't, and lets go of one that is.
    func toggle(_ device: BluetoothDevice) {
        guard let control, !busy.contains(device.id) else { return }
        busy.insert(device.id)
        Task {
            do {
                try await control.setConnected(!device.isConnected, device: device.path)
            } catch {
                print("[CacaoMenuBar] \(device.name) didn't \(device.isConnected ? "disconnect" : "connect"): \(error)")
            }
            busy.remove(device.id)
            await refresh()
        }
    }
}

/// Bluetooth's mark, with a menu: whether it's on, a switch, and the paired
/// devices, with a check by those connected. Choosing a device connects it
/// or lets it go. A computer with no Bluetooth shows nothing.
struct BluetoothStatus: View {

    @ObservedObject var bluetooth = Bluetooth.shared

    var body: some View {
        let state = bluetooth.state
        if state.adapter != nil {
            Menu {
                StatusLine(state.title)
                Button(state.isPowered ? "Turn Bluetooth Off" : "Turn Bluetooth On") {
                    bluetooth.setPowered(!state.isPowered)
                }
                if state.isPowered, !state.devices.isEmpty {
                    Divider()
                    ForEach(state.devices) { device in
                        Button(title(device)) {
                            bluetooth.toggle(device)
                        }
                        .disabled(bluetooth.busy.contains(device.id))
                    }
                }
            } label: {
                BluetoothMark()
                    .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 9, height: 14)
                    .opacity(state.isPowered ? 1 : 0.4)
            }
            .menuStyle(.borderlessButton)
        }
    }

    private func title(_ device: BluetoothDevice) -> String {
        if bluetooth.busy.contains(device.id) {
            return "    " + device.name + (device.isConnected ? ": Disconnecting…" : ": Connecting…")
        }
        return (device.isConnected ? "✓ " : "    ") + device.title
    }
}

/// Bluetooth's mark, drawn here: Cacao's symbols have none.
struct BluetoothMark: Shape {

    nonisolated func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0, 0.28))
        path.addLine(to: point(1, 0.74))
        path.addLine(to: point(0.5, 1))
        path.addLine(to: point(0.5, 0))
        path.addLine(to: point(1, 0.26))
        path.addLine(to: point(0, 0.72))
        return path
    }
}
