//
//  BluetoothStatus.swift
//  CacaoMenuBar
//
//  The computer's Bluetooth, for Control Center: turning it on and off, and
//  the paired devices to connect and let go, through BlueZ on the system
//  bus.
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
