//
//  AppCatalog.swift
//  CacaoShellKit
//

import Foundation

/// Every installed app, kept up to date: the desktop entries of every
/// `applications` folder of `XDG_DATA_HOME` and `XDG_DATA_DIRS`, read again
/// a moment after any of them changes. An app installed or removed, from
/// Flatpak, `linux-app install` or a package, is in the dock, the app grid
/// and the menu bar without logging out.
///
/// It isn't `ObservableObject`: the dock and the menu bar observe it and
/// publish what they show from it.
@MainActor
public final class AppCatalog {

    public static let shared = AppCatalog()

    /// Every application entry, by name, `NoDisplay` ones included, for
    /// naming running apps. Hidden ones are left out.
    public private(set) var entries: [DesktopEntry]

    /// The entries launchers list (`DesktopEntry.isShown`), by name.
    public private(set) var shown: [DesktopEntry]

    private let directories: [URL]

    private let desktops: [String]

    private var watcher: DirectoryWatcher?

    private var observers = [UUID: @MainActor () -> Void]()

    /// A catalog of the entries in some folders.
    ///
    /// - Parameters:
    ///   - directories: The `applications` folders, most important first.
    ///   - desktops: The session's desktops, for `OnlyShowIn` and `NotShowIn`.
    ///   - delay: How long the folders stay quiet before they're read again.
    public init(
        directories: [URL] = DesktopEntry.applicationDirectories(),
        desktops: [String] = DesktopEntry.currentDesktops(),
        delay: TimeInterval = 0.3
    ) {
        self.directories = directories
        self.desktops = desktops
        let entries = DesktopEntry.installed(in: directories)
        self.entries = entries
        shown = entries.filter { $0.isShown(desktops: desktops) }
        watcher = DirectoryWatcher(folders: directories, delay: delay) { [weak self, directories] in
            // Read on the watcher's queue, handed over on the main actor.
            let entries = DesktopEntry.installed(in: directories)
            Task { @MainActor in
                self?.update(entries)
            }
        }
    }

    /// Calls `changed` on the main actor each time the entries change,
    /// until the returned token is cancelled or released.
    public func observe(_ changed: @escaping @MainActor () -> Void) -> Observation {
        let id = UUID()
        observers[id] = changed
        return Observation { [weak self] in
            // Released anywhere; forgotten on the main actor.
            Task { @MainActor in
                self?.observers[id] = nil
            }
        }
    }

    /// The entry of a running app, by its Wayland `app_id`.
    public func entry(forAppID appID: String) -> DesktopEntry? {
        entries.first { $0.matches(appID: appID) }
    }

    /// The entry with a desktop file ID.
    public func entry(id: String) -> DesktopEntry? {
        entries.first { $0.id == id }
    }

    /// The shown entries a search finds (`DesktopEntry.matches(search:)`).
    public func search(_ text: String) -> [DesktopEntry] {
        shown.filter { $0.matches(search: text) }
    }

    func update(_ entries: [DesktopEntry]) {
        guard entries != self.entries else { return }
        self.entries = entries
        shown = entries.filter { $0.isShown(desktops: desktops) }
        for observer in observers.values {
            observer()
        }
    }

    /// Stops an observation when it's cancelled or released.
    public final class Observation: @unchecked Sendable {

        private var cancelling: (() -> Void)?

        init(_ cancel: @escaping () -> Void) {
            cancelling = cancel
        }

        public func cancel() {
            cancelling?()
            cancelling = nil
        }

        deinit {
            cancel()
        }
    }
}
