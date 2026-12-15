//
//  DockLink.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation
#if os(Linux)
import CacaoHost
import CDockClient
import SDL3Swift
#endif

/// The dock's link to the compositor over the private dock protocol
/// (`Protocols/cacao-dock-unstable-v1.xml`): where each app's windows
/// minimize to, and the Exposé trigger.
///
/// Icons report their frames in the dock's window, and the dock says which
/// apps each icon stands for. Each open app's windows then minimize to its
/// icon. Under a compositor without the protocol, such as sway, nothing is
/// sent.
@MainActor
final class DockLink {

    static let shared = DockLink()

    /// Each icon's frame in the dock's window, by the icon's ID.
    private var frames = [String: CGRect]()

    /// The `app_id`s of the open windows each icon stands for, by the
    /// icon's ID.
    private var apps = [String: Set<String>]()

    /// The targets the compositor has, by `app_id`.
    private var sent = [String: CGRect]()

    #if os(Linux)
    private var client: OpaquePointer?

    /// Whether the compositor was asked, so a missing manager is asked
    /// once.
    private var didConnect = false

    /// The surface the targets sent are on. The compositor drops them with
    /// the surface.
    private var surface: UnsafeMutableRawPointer?
    #endif

    private init() {}

    /// Whether the compositor takes the dock's requests.
    var isAvailable: Bool {
        #if os(Linux)
        return connect() != nil
        #else
        return false
        #endif
    }

    /// An icon moved, or was laid out for the first time.
    func setFrame(_ frame: CGRect, forIcon id: String) {
        guard frames[id] != frame else { return }
        frames[id] = frame
        sync()
    }

    /// The panel's frame in the dock's window, where it is when it shows.
    private var panel = CGRect.zero

    private var isHidden = false

    /// The panel grew or shrank.
    func setPanel(_ frame: CGRect) {
        // Its place up and down is the window's, also on its way out.
        panel = CGRect(
            x: frame.minX,
            y: DockLayout.windowHeight - DockLayout.margin - frame.height,
            width: frame.width,
            height: frame.height
        )
        setInput()
    }

    /// The panel went out of sight, or came back.
    func setHidden(_ isHidden: Bool) {
        self.isHidden = isHidden
        setInput()
    }

    /// Has the dock's window, which is as wide as the screen, take the
    /// pointer on the panel only, and with the panel hidden at the screen's
    /// edge under it.
    private func setInput() {
        #if os(Linux)
        guard !panel.isEmpty, SDL.currentVideoDriver == "wayland",
              let display = SDL.globalProperties.pointer("SDL.video.wayland.wl_display"),
              let surface = HostRuntime.windows.first?.window.properties.pointer("SDL.window.wayland.surface")
        else { return }
        // Down to the screen's edge, where the pointer is easily put, and
        // past it, since the window's height is rounded to whole points.
        let top = isHidden ? DockLayout.windowHeight - 2 : panel.minY
        let frame = CGRect(x: panel.minX, y: top, width: panel.width, height: DockLayout.windowHeight - top + 8)
        cdc_surface_set_input_rect(
            display, surface,
            Int32(frame.minX.rounded(.down)), Int32(frame.minY.rounded(.down)),
            Int32(frame.width.rounded(.up)), Int32(frame.height.rounded(.up))
        )
        #endif
    }

    /// The open windows changed: the `app_id`s each icon stands for now.
    func setApps(_ apps: [String: Set<String>]) {
        guard self.apps != apps else { return }
        self.apps = apps
        sync()
    }

    /// Starts Exposé, or ends it when it's showing in the same mode.
    func showExpose(_ mode: DockProtocol.ExposeMode, appID: String? = nil) {
        #if os(Linux)
        guard let client = connect() else { return }
        cdc_client_show_expose(client, CDCExposeMode(rawValue: mode.rawValue), appID)
        #endif
    }

    /// Sends the compositor what changed.
    private func sync() {
        #if os(Linux)
        guard let client = connect(),
              let surface = HostRuntime.windows.first?.window.properties.pointer("SDL.window.wayland.surface")
        else { return }
        if surface != self.surface {
            self.surface = surface
            sent = [:]
        }
        var targets = [String: CGRect]()
        for (icon, appIDs) in apps {
            guard let frame = frames[icon], !frame.isEmpty else { continue }
            for appID in appIDs {
                targets[appID] = frame
            }
        }
        for appID in sent.keys where targets[appID] == nil {
            cdc_client_unset_minimize_target(client, appID)
        }
        for (appID, frame) in targets where sent[appID] != frame {
            cdc_client_set_minimize_target(
                client, appID, surface,
                Int32(frame.minX.rounded()), Int32(frame.minY.rounded()),
                Int32(frame.width.rounded()), Int32(frame.height.rounded())
            )
        }
        sent = targets
        #endif
    }

    #if os(Linux)
    /// The manager, bound on SDL's Wayland connection when first asked,
    /// since the targets are on the dock's own surface.
    private func connect() -> OpaquePointer? {
        if !didConnect {
            didConnect = true
            if SDL.currentVideoDriver == "wayland",
               let display = SDL.globalProperties.pointer("SDL.video.wayland.wl_display") {
                client = cdc_client_create(display)
            }
            if client == nil {
                print("[CacaoDock] The compositor has no dock protocol, so windows don't minimize to their icons")
            }
        }
        return client
    }
    #endif
}
