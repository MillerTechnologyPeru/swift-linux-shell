//
//  KeptLaunchers.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// The apps kept in the dock, as the user left them: the saved launchers,
/// or the defaults until an app is kept or removed. They follow the apps
/// installed: an app removed leaves the dock, and until the dock has been
/// changed, its defaults are made again from the apps there are.
@MainActor
final class KeptLaunchers: ObservableObject {

    static let shared = KeptLaunchers()

    /// The launchers' desktop entries, in the dock's order.
    @Published private(set) var entries: [DesktopEntry]

    /// How many icons the dock has room for, besides the trash: the
    /// launchers it opened with, or `Launchers.minimumRoom` when they're
    /// fewer, and a few running apps without one. A layer
    /// surface keeps the size it opened with, so an app kept later takes
    /// one of the running apps' places until the dock next opens.
    let capacity: Int

    private var launchers: DockLaunchers

    /// Whether the user has kept, removed or moved a launcher, so the
    /// launchers are theirs and not the defaults.
    private var isSaved: Bool

    private var observation: AppCatalog.Observation?

    private init() {
        let saved = DockLaunchers.load()
        let launchers = saved ?? Self.defaults
        let entries = launchers.entries(among: Launchers.installed)
        self.launchers = launchers
        self.entries = entries
        isSaved = saved != nil
        capacity = max(entries.count, Launchers.minimumRoom) + DockView.otherAppSlots
        observation = AppCatalog.shared.observe { [weak self] in
            self?.appsChanged()
        }
    }

    /// Files, Software and Settings, those that are installed.
    private static var defaults: DockLaunchers {
        .defaults(among: AppCatalog.shared.shown)
    }

    private func appsChanged() {
        if !isSaved {
            launchers = Self.defaults
        }
        entries = launchers.entries(among: Launchers.installed)
    }

    func contains(_ entry: DesktopEntry) -> Bool {
        launchers.contains(entry.id)
    }

    /// Keeps an app in the dock, after the others.
    func keep(_ entry: DesktopEntry) {
        launchers.add(entry.id)
        changed()
    }

    func remove(_ entry: DesktopEntry) {
        launchers.remove(entry.id)
        changed()
    }

    /// Moves a launcher to the place another has.
    func move(_ entry: DesktopEntry, toPlaceOf other: DesktopEntry) {
        guard entry.id != other.id else { return }
        launchers.move(entry.id, toPlaceOf: other.id)
        changed()
    }

    private func changed() {
        isSaved = true
        entries = launchers.entries(among: Launchers.installed)
        do {
            try launchers.save()
        } catch {
            print("[CacaoDock] Could not save the dock's launchers: \(error)")
        }
    }
}
