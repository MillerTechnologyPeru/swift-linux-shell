//
//  BarBackground.swift
//  CacaoMenuBar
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

/// What the menu bar is drawn on, the same as the dock. Its window has no
/// background of its own, so that with effects on the desktop shows through
/// this, blurred by a compositor that blurs; with them off it covers the
/// desktop.
struct BarBackground: View {

    @ObservedObject var effects = Effects.shared

    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(Color(white: ShellMaterial.white(isDark: colorScheme == .dark)))
            .opacity(ShellMaterial.opacity(hasEffects: effects.isOn, isHighContrast: contrast == .increased))
    }
}
