//
//  WindowPolicy.swift
//  CacaoWindowServer
//

import CWLRoots
import CacaoShellKit
import Foundation

/// Where windows go and which one has focus. Each form factor has its own
/// policy, so tablet and phone modes add a policy instead of changing the
/// desktop's.
@MainActor
protocol WindowPolicy: AnyObject {

    /// A window appeared on screen.
    func windowMapped(_ window: Window, server: WindowServer)

    /// A window left the screen, or is about to be destroyed.
    func windowUnmapped(_ window: Window, server: WindowServer)

    /// The user pressed a pointer button over a window.
    func windowClicked(_ window: Window, server: WindowServer)

    /// A window became a status item's, or stopped being one, or its item
    /// moved. See `Window.statusItemAnchor`.
    func windowStatusItemChanged(_ window: Window, server: WindowServer)

    /// The menu bar or dock reserved a different area.
    func usableAreaChanged(_ area: CWLBox, server: WindowServer)

    // Requests from windows, the dock, or other apps. Nothing happens
    // unless the policy acts.

    /// The window asked to be moved with the pointer, as from its title bar.
    func windowRequestedMove(_ window: Window, server: WindowServer)

    /// The window asked to be resized with the pointer from some edges.
    func windowRequestedResize(_ window: Window, edges: CWLEdges, server: WindowServer)

    func windowRequestedMaximize(_ window: Window, _ maximized: Bool, server: WindowServer)

    func windowRequestedFullscreen(_ window: Window, _ fullscreen: Bool, server: WindowServer)

    func windowRequestedMinimize(_ window: Window, _ minimized: Bool, server: WindowServer)

    /// The dock, or another app through xdg-activation, asked for the
    /// window to come forward.
    func windowRequestedActivation(_ window: Window, server: WindowServer)

    /// A key was pressed with Control, Alt or Super held. Returns whether
    /// the policy took it; otherwise it goes to the focused window.
    func shortcut(_ shortcut: Shortcut, server: WindowServer) -> Bool

    /// One of the computer's own keys was pressed, such as those for the
    /// volume, which work while the session is locked too. Returns whether
    /// it was one.
    func hardwareKey(_ shortcut: Shortcut, server: WindowServer) -> Bool

    /// The pointer moved a window, or let go of it at a point.
    func windowDragged(_ window: Window, to point: CGPoint, phase: CWLDragPhase, server: WindowServer)

    /// The pointer came into the screen's hot corner.
    func hotCorner(server: WindowServer)

    /// There are to be more spaces, or fewer.
    func spacesChanged(server: WindowServer)

    /// The modifiers held changed, as when Super is let go.
    func modifiersChanged(_ modifiers: CWLModifiers, server: WindowServer)

    /// The left button went down on the title bar the compositor draws for
    /// the window, at a point in the title bar.
    func windowTitleBarPressed(_ window: Window, at point: CGPoint, server: WindowServer)

    /// The left button came up after going down on the window's title bar,
    /// at a point in the title bar, which may be outside it.
    func windowTitleBarReleased(_ window: Window, at point: CGPoint, server: WindowServer)

    /// Exposé was asked for, as by the dock: started, or ended when it's
    /// showing.
    func expose(_ mode: DockProtocol.ExposeMode, appID: String?, server: WindowServer)

    /// During Exposé, a window was clicked, or the desktop (nil).
    func exposeChose(_ window: Window?, server: WindowServer)

    /// During Exposé, a key was pressed that no shortcut took.
    func exposeKey(_ keysym: UInt32, server: WindowServer)
}

/// A key pressed with modifiers, for the shell's own shortcuts.
struct Shortcut {

    /// The XKB keysym, in lowercase.
    var keysym: UInt32

    var modifiers: CWLModifiers

    /// Super, the key Mac apps use as Command.
    var hasSuper: Bool { modifiers.rawValue & CWLModifierLogo.rawValue != 0 }

    var hasShift: Bool { modifiers.rawValue & CWLModifierShift.rawValue != 0 }

    var hasControl: Bool { modifiers.rawValue & CWLModifierControl.rawValue != 0 }

    var hasAlt: Bool { modifiers.rawValue & CWLModifierAlt.rawValue != 0 }

    /// XKB's Tab, and what it is with Shift held.
    static let tab: UInt32 = 0xff09
    static let backTab: UInt32 = 0xfe20

    /// XKB's Escape.
    static let escape: UInt32 = 0xff1b

    /// XKB's arrows.
    static let left: UInt32 = 0xff51
    static let right: UInt32 = 0xff53

    /// XKB's names for the computer's own keys, and what each asks the
    /// shell for.
    static let hardwareKeys: [UInt32: WindowServerActions.Action] = [
        0x1008ff11: .volumeDown,
        0x1008ff12: .volumeMute,
        0x1008ff13: .volumeUp,
        0x1008ff02: .brightnessUp,
        0x1008ff03: .brightnessDown,
        0x1008ff04: .keyboardLight,
        0x1008ff05: .keyboardBrightnessUp,
        0x1008ff06: .keyboardBrightnessDown,
        0x1008ff2a: .powerButton,
        0x1008ff2f: .sleep,
    ]
}

@MainActor
func makePolicy(for formFactor: FormFactor) -> any WindowPolicy {
    switch formFactor {
    case .desktop:
        return DesktopPolicy()
    case .tablet, .phone:
        // Desktop is finished before the other modes start.
        log("\(formFactor) mode is not implemented yet; using desktop")
        return DesktopPolicy()
    }
}
