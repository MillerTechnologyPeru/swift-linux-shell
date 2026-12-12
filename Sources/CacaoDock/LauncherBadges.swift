//
//  LauncherBadges.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// Apps' badges, progress and urgency for their launchers, from
/// `com.canonical.Unity.LauncherEntry`, as other docks read them.
@MainActor
final class LauncherBadges: ObservableObject {

    static let shared = LauncherBadges()

    /// Each app's state, by desktop file ID.
    @Published private(set) var entries = [String: LauncherEntryState]()

    private var launcherEntries: LauncherEntries?

    /// Apps that showed a window before the bus was reached.
    private var seenBeforeStart = Set<String>()

    private init() {
        Task {
            await start()
        }
    }

    /// The state for an app, by its desktop entry or its `app_id`.
    func state(for entry: DesktopEntry) -> LauncherEntryState? {
        entries[entry.id] ?? entries.first { entry.matches(appID: $0.key) }?.value
    }

    func state(forAppID appID: String) -> LauncherEntryState? {
        entries[appID] ?? entries.first { $0.key.lowercased() == appID.lowercased() }?.value
    }

    /// The ID an app's entry is kept by, for a desktop entry or an
    /// `app_id`: an app with one is running, with or without a window.
    func id(for entry: DesktopEntry) -> String? {
        entries[entry.id] != nil ? entry.id : entries.keys.first { entry.matches(appID: $0) }
    }

    /// Asks a running app with no window to come forward. One that
    /// doesn't take the request is launched from its desktop entry, which
    /// is how an app that was never asked this way is brought forward.
    func activate(_ id: String, entry: DesktopEntry?) {
        Task {
            if await launcherEntries?.activate(id) != true, let entry {
                Launchers.launch(entry)
            }
        }
    }

    /// An app showed a window: one that owns its `app_id` on the bus is
    /// then known to be running after its windows close.
    func sawWindow(appID: String) {
        guard let launcherEntries else {
            seenBeforeStart.insert(appID)
            return
        }
        Task {
            await launcherEntries.sawWindow(appID: appID)
        }
    }

    private func start() async {
        do {
            let connection = try await DBusConnection.connect(to: .session)
            let launcherEntries = LauncherEntries(connection: connection)
            self.launcherEntries = launcherEntries
            let updates = try await launcherEntries.start()
            for appID in seenBeforeStart {
                Task {
                    await launcherEntries.sawWindow(appID: appID)
                }
            }
            seenBeforeStart = []
            for await entries in updates {
                self.entries = entries
                DockMenus.shared.follow(entries, on: connection)
            }
        } catch {
            print("[CacaoDock] Apps' badges aren't available: \(error)")
        }
    }
}
