//
//  LevelDisplay.swift
//  CacaoMenuBar
//
//  The volume or a brightness, shown for a moment over everything when one
//  of the keyboard's keys changes it.
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// What the display shows, and for how long.
@MainActor
final class LevelDisplay: ObservableObject {

    static let shared = LevelDisplay()

    static let windowID = "level-display"

    /// How long it stays after the last press.
    static let duration: Duration = .milliseconds(1500)

    struct Level: Equatable {

        var symbolName: String

        /// From 0 to 1.
        var value: Double
    }

    @Published private(set) var level: Level?

    private var expiry: Task<Void, Never>?

    private init() { }

    func show(_ volume: VolumeState) {
        guard volume.isAvailable else { return }
        show(Level(symbolName: volume.symbolName, value: volume.isMuted ? 0 : volume.volume / volume.limit))
    }

    /// A light, as a key has just had it made.
    func show(_ light: Backlight, brightness: UInt32) {
        var light = light
        light.brightness = brightness
        let symbolName = light.subsystem == "leds" ? "keyboard" : light.level < 0.5 ? "sun.min" : "sun.max"
        show(Level(symbolName: symbolName, value: light.level))
    }

    private func show(_ level: Level) {
        self.level = level
        SystemActions.shared.openWindow?(id: Self.windowID)
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: Self.duration)
            guard !Task.isCancelled else { return }
            self?.level = nil
            Notifications.shared.dismissWindow?(id: Self.windowID)
        }
    }
}

/// The display: a symbol and a bar, on a panel that's seen through as the
/// dock is.
struct LevelDisplayView: View {

    static let width: CGFloat = 240

    static let height: CGFloat = 52

    @ObservedObject var display = LevelDisplay.shared

    @ObservedObject var effects = Effects.shared

    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.colorSchemeContrast) private var contrast

    private static let bar: CGFloat = 164

    var body: some View {
        let level = display.level ?? LevelDisplay.Level(symbolName: "speaker", value: 0)
        HStack(spacing: 14) {
            Image(systemName: level.symbolName)
                .font(.system(size: 20))
                .frame(width: 26)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: Self.bar, height: 6)
                Capsule()
                    .fill(Color.primary.opacity(0.85))
                    .frame(width: max(Self.bar * min(max(level.value, 0), 1), 0), height: 6)
            }
        }
        .frame(width: Self.width, height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(white: ShellMaterial.white(isDark: colorScheme == .dark)))
                .opacity(ShellMaterial.opacity(hasEffects: effects.isOn, isHighContrast: contrast == .increased))
        }
    }
}
