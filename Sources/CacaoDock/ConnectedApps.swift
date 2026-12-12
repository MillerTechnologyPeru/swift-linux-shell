//
//  ConnectedApps.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation
#if os(Linux)
import CDockClient
#endif

/// The apps that have shown a window and are still connected to the
/// compositor, with or without a window now: how the dock knows an app
/// with every window closed is running, when the app says nothing of
/// itself on the bus.
///
/// The compositor tells them over the private dock protocol
/// (`Protocols/cacao-dock-unstable-v1.xml`), bound on the window list's
/// connection, and `RunningWindows` says when that connection has been
/// read. Under a compositor without the protocol, such as sway, there are
/// none. An X11 app is among them while the process its window names is
/// running, since its windows come through the X server's one client.
@MainActor
final class ConnectedApps: ObservableObject {

    static let shared = ConnectedApps()

    /// The `app_id`s connected.
    @Published private(set) var appIDs = Set<String>()

    #if os(Linux)
    private var client: OpaquePointer?

    /// Whether the compositor was asked, so a missing manager is asked
    /// once.
    private var didConnect = false
    #endif

    private init() {}

    /// The `app_id` an app is connected by, for its desktop entry.
    func id(for entry: DesktopEntry) -> String? {
        appIDs.contains(entry.id) ? entry.id : appIDs.sorted().first { entry.matches(appID: $0) }
    }

    #if os(Linux)
    /// The window list's connection was read: takes the apps that came or
    /// went.
    func dispatch() {
        if !didConnect, let display = RunningWindows.shared.display {
            didConnect = true
            client = cdc_client_create(display)
            if let client {
                cdc_client_set_app_callback(client, { _, appID, connected in
                    guard let appID else { return }
                    let id = String(cString: appID)
                    // Called from `cdc_client_dispatch`, on the main thread.
                    MainActor.assumeIsolated {
                        ConnectedApps.shared.set(id, connected: connected)
                    }
                }, nil)
            }
        }
        if let client {
            cdc_client_dispatch(client)
        }
    }

    /// The window list's connection is closing.
    func disconnect() {
        if let client {
            cdc_client_destroy(client)
        }
        client = nil
        didConnect = false
        appIDs = []
    }
    #endif

    private func set(_ id: String, connected: Bool) {
        if connected {
            appIDs.insert(id)
        } else {
            appIDs.remove(id)
        }
    }
}
