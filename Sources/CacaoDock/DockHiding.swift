//
//  DockHiding.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation
#if os(Linux)
import CacaoHost
#endif

/// The dock out of sight until the pointer is at the bottom of the screen,
/// when the setting says so. Windows then have its room, which is the
/// window server's part.
@MainActor
final class DockHiding: ObservableObject {

    static let shared = DockHiding()

    @Published private(set) var isHidden = false {
        didSet { DockLink.shared.setHidden(isHidden) }
    }

    /// The setting.
    private var hides = false

    private var isPointerInside = false

    /// The hiding or showing to come.
    private var pending: Task<Void, Never>?

    /// How long the pointer is at the edge before the dock comes, so one
    /// passing through doesn't bring it, and gone before the dock goes.
    private static let showDelay = Duration.milliseconds(75)

    private static let hideDelay = Duration.milliseconds(300)

    private static let slide = Animation.easeInOut(duration: 0.2)

    private init() {
        Task {
            for await options in DesktopOptions.follow(DockLayout.namespace) {
                hides = options[.hidesDock]
                update()
            }
        }
    }

    /// The pointer came to the dock's window or left it: to what there is
    /// of it, the panel or the screen's edge.
    func pointer(isInside: Bool) {
        isPointerInside = isInside
        update()
    }

    private func update() {
        let hidden = hides && !isPointerInside
        pending?.cancel()
        guard hidden != isHidden else { return }
        pending = Task {
            try? await Task.sleep(for: hidden ? Self.hideDelay : Self.showDelay)
            // An icon's menu is open, with the pointer on it.
            while hidden, Self.hasMenu, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled else { return }
            withAnimation(Effects.shared.isOn ? Self.slide : nil) {
                isHidden = hidden
            }
        }
    }

    private static var hasMenu: Bool {
        #if os(Linux)
        !HostRuntime.popups.isEmpty
        #else
        false
        #endif
    }
}
