//
//  Icons.swift
//  CacaoMenuBar
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// The desktop's icons by name, for views: they're drawn again when the
/// icon theme changes.
@MainActor
final class Icons: ObservableObject {

    static let shared = Icons()

    /// The icon theme's name.
    @Published private(set) var themeName = ThemedIcons.shared.themeName

    private init() {
        Task {
            for await name in ThemedIcons.shared.follow() {
                themeName = name
            }
        }
    }

    /// An icon by its name in the theme, at a size in points. `folder` is
    /// a folder of the app's own icons, asked first.
    func icon(named name: String?, size: Int, folder: String? = nil) -> ThemedIcon? {
        ThemedIcons.shared.icon(named: name, size: size, folder: folder)
    }
}
