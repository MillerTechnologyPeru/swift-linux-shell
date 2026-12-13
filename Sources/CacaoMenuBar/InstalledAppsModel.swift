//
//  InstalledAppsModel.swift
//  CacaoMenuBar
//

import CacaoSDL
import CacaoShellKit

/// The installed apps, published for the menu bar's views: the system menu
/// enables System Settings… once Settings is installed.
@MainActor
final class InstalledAppsModel: ObservableObject {

    static let shared = InstalledAppsModel()

    @Published private(set) var entries: [DesktopEntry]

    private var observation: AppCatalog.Observation?

    private init() {
        entries = AppCatalog.shared.entries
        observation = AppCatalog.shared.observe { [weak self] in
            self?.entries = AppCatalog.shared.entries
        }
    }
}
