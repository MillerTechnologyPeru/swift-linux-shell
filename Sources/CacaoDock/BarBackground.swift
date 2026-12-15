//
//  BarBackground.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// Whether the desktop's effects are on, for views: they're drawn again
/// when the setting changes.
@MainActor
final class Effects: ObservableObject {

    static let shared = Effects()

    @Published private(set) var isOn = AppearanceSettings.defaultEffects

    private init() {
        Task {
            for await isOn in DesktopEffects.follow() {
                self.isOn = isOn
            }
        }
    }
}

/// What the grid of apps is drawn on. Its window has no background of its own,
/// so that with effects on the desktop shows through this, blurred by a
/// compositor that blurs; with them off it covers the desktop.
struct BarBackground: View {

    @ObservedObject var effects = Effects.shared

    @Environment(\.colorScheme) private var colorScheme

    /// How much of the desktop is covered with effects on.
    static let opacity = 0.78

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.97))
            .opacity(effects.isOn ? Self.opacity : 1)
    }
}

/// The dock's panel: rounded, with a line of light along its edge. With
/// effects on it's seen through, more than the bar is, since it has icons
/// on it and no text.
struct DockPanel: View {

    let cornerRadius: CGFloat

    @ObservedObject var effects = Effects.shared

    @Environment(\.colorScheme) private var colorScheme

    /// How much of the desktop is covered with effects on.
    static let opacity = 0.55

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let isDark = colorScheme == .dark
        shape
            .fill(isDark ? Color(white: 0.16) : Color(white: 0.95))
            .opacity(effects.isOn ? Self.opacity : 1)
            .overlay {
                shape.strokeBorder(Color.white.opacity(isDark ? 0.18 : 0.6), lineWidth: 1)
            }
    }
}
