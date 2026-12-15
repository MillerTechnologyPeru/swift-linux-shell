//
//  NightLightKeeper.swift
//  CacaoWindowServer
//

import CacaoShellKit
import Foundation

/// Keeps the screens as warm as Night Light has them at the time.
@MainActor
final class NightLightKeeper {

    private let show: (_ red: Double, _ green: Double, _ blue: Double) -> Void

    /// The event loop's thread, which has no run loop of its own.
    private let queue: MainThreadQueue

    private var nightLight = NightLight()

    /// What the screens have now.
    private var temperature = NightLight.daylight

    /// Until when it's shown whatever the time, as its warmth is chosen.
    private var previewEnd = Date.distantPast

    /// Counts what's waited for, so only the last is acted on.
    private var waits = 0

    /// How often the time is looked at, how long a chosen warmth is shown,
    /// and how far the screens go in how long, to get somewhere in about a
    /// second.
    private static let interval: TimeInterval = 20
    private static let previewTime: TimeInterval = 5
    private static let step = 150.0
    private static let stepTime: TimeInterval = 0.04

    init(queue: MainThreadQueue, show: @escaping (_ red: Double, _ green: Double, _ blue: Double) -> Void) {
        self.queue = queue
        self.show = show
    }

    /// Follows the settings.
    func follow(_ nightLight: NightLight) {
        guard nightLight != self.nightLight else { return }
        let before = self.nightLight
        self.nightLight = nightLight
        if !nightLight.isOn {
            previewEnd = .distantPast
        } else if before.isOn, nightLight.temperature != before.temperature {
            previewEnd = Date(timeIntervalSinceNow: Self.previewTime)
        }
        if nightLight.isOn != before.isOn {
            log("Night Light is \(nightLight.isOn ? "on, to \(Int(nightLight.temperature)) K" : "off")")
        }
        update()
    }

    /// Goes towards the temperature for now, and again after a while.
    private func update() {
        let preview = previewEnd.timeIntervalSinceNow
        let wanted = preview > 0 ? nightLight.temperature : nightLight.temperature(at: Date(), in: .current)
        if wanted != temperature {
            temperature += min(max(wanted - temperature, -Self.step), Self.step)
            let tint = NightLight.tint(temperature)
            show(tint.red, tint.green, tint.blue)
            if temperature == wanted {
                log("The screens are at \(Int(temperature)) K")
            }
        }
        if temperature != wanted {
            wait(Self.stepTime)
        } else if preview > 0 {
            wait(preview)
        } else if nightLight.isOn {
            wait(Self.interval)
        } else {
            waits += 1
        }
    }

    private func wait(_ time: TimeInterval) {
        waits += 1
        let wait = waits
        Task.detached { [queue] in
            try? await Task.sleep(for: .seconds(time))
            queue.async { [weak self] in
                guard let self, self.waits == wait else { return }
                self.update()
            }
        }
    }
}
