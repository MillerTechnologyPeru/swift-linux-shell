//
//  DesktopPolicy.swift
//  CacaoWindowServer
//

import CWLRoots
import CacaoShellKit
import Foundation

/// Free-floating windows: new windows cascade from the top left of the
/// usable area and take focus, a click focuses and raises, and when the
/// focused window goes away the one focused before it takes over.
///
/// Maximized windows fill the area the menu bar and dock leave, and ones
/// dropped at a side of the screen half of it; full-screen ones cover the whole screen, above both. Minimized windows are hidden
/// until the dock or another app brings them back.
@MainActor
final class DesktopPolicy: WindowPolicy {

    /// How far each new window is offset from the last.
    let cascadeStep: Int32 = 32

    /// The margin between the usable area's edge and the first window.
    let margin: Int32 = 24

    private var cascadeIndex: Int32 = 0

    /// The last press on a title bar, to tell a double click.
    private var lastTitleBarPress: (window: ObjectIdentifier, time: Date)?

    /// The last press a window asked to be moved by: a window that draws its
    /// own title bar asks to be moved at each press on it, so a second one
    /// soon after is a double click there.
    private var lastMoveRequest: (window: ObjectIdentifier, time: Date)?

    /// How soon a second press on a title bar is a double click.
    let doubleClickInterval: TimeInterval = 0.4

    func windowMapped(_ window: Window, server: WindowServer) {
        if let anchor = window.statusItemAnchor {
            place(window, under: anchor, server: server)
            window.isPlaced = true
        } else if !window.isPlaced {
            place(window, in: server.pointerUsableArea)
            window.isPlaced = true
        }
        server.focus(window)
    }

    func windowStatusItemChanged(_ window: Window, server: WindowServer) {
        window.updateTitleBar()
        guard window.isMapped, let anchor = window.statusItemAnchor else { return }
        place(window, under: anchor, server: server)
    }

    func windowUnmapped(_ window: Window, server: WindowServer) {
        guard server.focusedWindow == nil else { return }
        focusNext(after: window, server: server)
    }

    func hardwareKey(_ shortcut: Shortcut, server: WindowServer) -> Bool {
        // Whatever is held with them. The menu bar has the connections to
        // the sound server and the system.
        guard let action = Shortcut.hardwareKeys[shortcut.keysym] else { return false }
        server.requestShellAction(action)
        return true
    }

    func shortcut(_ shortcut: Shortcut, server: WindowServer) -> Bool {
        if switchApps(shortcut, server: server) {
            return true
        }
        if let command = server.shortcuts.command(for: shortcut) {
            return perform(command, server: server)
        }
        return spaceShortcut(shortcut, server: server)
    }

    /// Does what a shortcut is for. Returns false for one with nothing to
    /// do, whose keys are the app's.
    private func perform(_ command: ShortcutTable.Command, server: WindowServer) -> Bool {
        guard case let .action(action) = command else {
            if case let .run(line) = command {
                AppLauncher.run(command: line)
            }
            return true
        }
        switch action {
        case .logOutNow:
            // Without asking.
            server.logOut()
        case .logOut:
            // These have a dialog, which the shell shows.
            server.requestShellAction(.logOut)
        case .lockScreen:
            server.requestShellAction(.lockScreen)
        case .forceQuit:
            server.requestShellAction(.forceQuit)
        case .screenshot:
            Self.screenshot([])
        case .screenshotScreen:
            Self.screenshot(["--screen"])
        case .screenshotScreenToClipboard:
            Self.screenshot(["--screen", "--clipboard"])
        case .screenshotArea:
            Self.screenshot(["--area"])
        case .screenshotAreaToClipboard:
            Self.screenshot(["--area", "--clipboard"])
        case .showApps:
            // In the dock's grid.
            server.requestShellAction(.showApps)
        case .nextKeyboardLayout:
            // With one layout, the key is the app's.
            return server.selectNextKeyboardLayout()
        case .showWindows:
            expose(.allWindows, appID: nil, server: server)
        case .showAppWindows:
            expose(.appWindows, appID: server.focusedWindow?.appID, server: server)
        case .showDesktop:
            expose(.desktop, appID: nil, server: server)
        case .previousSpace:
            show(space: server.currentSpace - 1, server: server)
        case .nextSpace:
            show(space: server.currentSpace + 1, server: server)
        case .moveToPreviousSpace, .moveToNextSpace:
            if let window = server.focusedWindow {
                move(window, toSpace: server.currentSpace + (action == .moveToNextSpace ? 1 : -1), server: server)
            }
        }
        return true
    }

    /// Starts the screenshot tools, CacaoScreenshot: with no arguments, its
    /// toolbar.
    private static func screenshot(_ arguments: [String]) {
        AppLauncher.run(command: (["CacaoScreenshot"] + arguments).joined(separator: " "))
    }

    // MARK: Switching apps

    /// The apps and the one picked, from Command-Tab until Command is let
    /// go.
    private var switcher: AppSwitcher?

    /// The app a window is, to switch to: its `app_id`, or its title when it
    /// has none.
    private static func app(of window: Window) -> String? {
        window.appID ?? window.title
    }

    /// The windows to switch between: every one, minimized too, but for
    /// status items', which go away by themselves. Those on other spaces are
    /// among them unless the settings say not.
    private static func switchableWindows(_ server: WindowServer) -> [Window] {
        let space = server.options[.switchesWithinSpace] ? server.currentSpace : nil
        return server.mappedWindows.filter { $0.statusItemAnchor == nil && (space == nil || $0.space == space) }
    }

    /// Command-Tab for the app used before, and Shift-Command-Tab the other
    /// way. While Command is held, Tab goes on, as do the arrows, and Escape
    /// stays with the app there was. No other key reaches an app then.
    private func switchApps(_ shortcut: Shortcut, server: WindowServer) -> Bool {
        let isTab = shortcut.keysym == Shortcut.tab || shortcut.keysym == Shortcut.backTab
        guard var switcher else {
            guard isTab, shortcut.hasSuper, !shortcut.hasControl, !shortcut.hasAlt else { return false }
            if exposeMode != nil {
                endExpose(focusing: nil, server: server)
            }
            let started = AppSwitcher(
                windows: Self.switchableWindows(server).compactMap(Self.app),
                focused: server.focusedWindow.flatMap(Self.app),
                backwards: shortcut.hasShift
            )
            self.switcher = started
            if let started {
                server.showAppSwitcher(started)
            }
            return true
        }
        switch shortcut.keysym {
        case Shortcut.tab, Shortcut.backTab:
            switcher.move(by: shortcut.hasShift ? -1 : 1)
        case Shortcut.right:
            switcher.move(by: 1)
        case Shortcut.left:
            switcher.move(by: -1)
        case Shortcut.escape:
            self.switcher = nil
            server.showAppSwitcher(AppSwitcher())
            return true
        default:
            return true
        }
        self.switcher = switcher
        server.showAppSwitcher(switcher)
        return true
    }

    /// Command was let go: the picked app comes forward, with the window of
    /// it used last, or a minimized one when it has no other.
    func modifiersChanged(_ modifiers: CWLModifiers, server: WindowServer) {
        guard let switcher, modifiers.rawValue & CWLModifierLogo.rawValue == 0 else { return }
        self.switcher = nil
        server.showAppSwitcher(AppSwitcher())
        // It may have quit meanwhile.
        let windows = Self.switchableWindows(server).filter { Self.app(of: $0) == switcher.picked }
        if let window = windows.first(where: { !$0.isMinimized }) ?? windows.first {
            windowRequestedActivation(window, server: server)
        }
    }

    // MARK: Exposé

    /// What Exposé shows while it's showing.
    private var exposeMode: DockProtocol.ExposeMode?

    func expose(_ mode: DockProtocol.ExposeMode, appID: String?, server: WindowServer) {
        if exposeMode != nil {
            endExpose(focusing: nil, server: server)
            return
        }
        let windows = server.visibleWindows
        let shown: [Window]
        switch mode {
        case .allWindows:
            shown = windows
        case .appWindows:
            guard let appID else { return }
            shown = windows.filter { $0.appID == appID }
        case .desktop:
            shown = []
        }
        guard mode == .desktop || !shown.isEmpty else { return }
        server.beginExpose()
        exposeMode = mode
        for window in windows where !shown.contains(where: { $0 === window }) {
            window.hideForExpose()
        }
        let boxes = Self.exposeLayout(count: shown.count, in: server.usableArea)
        for (window, box) in zip(shown, boxes) {
            window.showPreview(in: box)
        }
    }

    func hotCorner(server: WindowServer) {
        // An app that fills the screen has its corners too.
        guard server.focusedWindow?.isFullscreen != true else { return }
        expose(.allWindows, appID: nil, server: server)
    }

    func exposeChose(_ window: Window?, server: WindowServer) {
        endExpose(focusing: window, server: server)
    }

    func exposeKey(_ keysym: UInt32, server: WindowServer) {
        if keysym == Shortcut.escape {
            endExpose(focusing: nil, server: server)
        }
    }

    private func endExpose(focusing window: Window?, server: WindowServer) {
        exposeMode = nil
        server.endExpose()
        if let window {
            server.focus(window)
        }
    }

    /// Boxes for windows in a grid filling an area, in reading order, with
    /// room between them.
    static func exposeLayout(count: Int, in area: CWLBox) -> [CWLBox] {
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        let margin: Int32 = 48
        let spacing: Int32 = 24
        let width = area.width - margin * 2
        let height = area.height - margin * 2
        // As many columns as keep the cells about as wide as the area's
        // shape suggests.
        let aspect = Double(width) / Double(max(height, 1))
        let columns = max(1, min(count, Int((Double(count) * aspect).squareRoot().rounded(.up))))
        let rows = Int((Double(count) / Double(columns)).rounded(.up))
        let cellWidth = (width - spacing * Int32(columns - 1)) / Int32(columns)
        let cellHeight = (height - spacing * Int32(rows - 1)) / Int32(rows)
        return (0..<count).map { index in
            let row = index / columns
            let column = index % columns
            // The last row's cells are centered.
            let inRow = row == rows - 1 ? count - row * columns : columns
            let rowWidth = Int32(inRow) * cellWidth + Int32(inRow - 1) * spacing
            let left = area.x + margin + (width - rowWidth) / 2
            return CWLBox(
                x: left + Int32(column) * (cellWidth + spacing),
                y: area.y + margin + Int32(row) * (cellHeight + spacing),
                width: cellWidth,
                height: cellHeight
            )
        }
    }

    // MARK: Spaces

    /// Control and a digit: that space.
    private func spaceShortcut(_ shortcut: Shortcut, server: WindowServer) -> Bool {
        guard shortcut.combination == [.control], let space = (0..<min(server.spaceCount, 9)).first(where: {
            shortcut.keysym == UInt32(UInt8(ascii: "1")) + UInt32($0)
        }) else { return false }
        show(space: space, server: server)
        return true
    }

    /// Shows a space and focuses the window used last on it.
    func show(space: Int, server: WindowServer) {
        guard (0..<server.spaceCount).contains(space), space != server.currentSpace else { return }
        if exposeMode != nil {
            endExpose(focusing: nil, server: server)
        }
        server.showSpace(space)
        if let next = server.visibleWindows.first {
            server.focus(next)
        } else {
            server.clearFocus()
        }
    }

    /// Moves a window to another space, and goes there with it.
    func move(_ window: Window, toSpace space: Int, server: WindowServer) {
        guard (0..<server.spaceCount).contains(space), space != window.space else { return }
        window.setSpace(space)
        server.showSpace(space)
        server.focus(window)
    }

    /// With fewer, the windows on those that went are on the last, which is
    /// shown if one of them was.
    func spacesChanged(server: WindowServer) {
        let last = server.spaceCount - 1
        for window in server.mappedWindows where window.space > last {
            window.setSpace(last)
        }
        if server.currentSpace > last {
            show(space: last, server: server)
        }
    }

    // MARK: Title bars

    func windowTitleBarPressed(_ window: Window, at point: CGPoint, server: WindowServer) {
        server.focus(window)
        // The buttons act when the pointer comes up on them.
        if let button = TitleBar.button(at: point, width: Int(window.geometry.width)) {
            window.pressedTitleBarButton = button
            lastTitleBarPress = nil
            return
        }
        let now = Date()
        if let last = lastTitleBarPress, last.window == ObjectIdentifier(window),
           now.timeIntervalSince(last.time) < doubleClickInterval {
            // A double click zooms, as the maximize button does.
            lastTitleBarPress = nil
            windowRequestedMaximize(window, !window.isMaximized, server: server)
            return
        }
        lastTitleBarPress = (ObjectIdentifier(window), now)
        if !window.isFullscreen {
            beginMove(window)
        }
    }

    func windowTitleBarReleased(_ window: Window, at point: CGPoint, server: WindowServer) {
        guard let pressed = window.pressedTitleBarButton else { return }
        window.pressedTitleBarButton = nil
        guard TitleBar.button(at: point, width: Int(window.geometry.width)) == pressed else { return }
        switch pressed {
        case .close:
            window.close()
        case .minimize:
            windowRequestedMinimize(window, true, server: server)
        case .maximize:
            windowRequestedMaximize(window, !window.isMaximized, server: server)
        @unknown default:
            // A button Cacao's layouts gain later; the title bar shows only
            // these.
            break
        }
    }

    func windowClicked(_ window: Window, server: WindowServer) {
        server.focus(window)
    }

    func usableAreaChanged(_ area: CWLBox, server: WindowServer) {
        // Keep each window's top left inside its screen's area, so the
        // menu bar never covers a title bar, and maximized windows filling
        // it. A window whose screen went is on the nearest one now.
        for window in server.mappedWindows {
            if window.isFullscreen {
                window.setFrame(server.outputBox(of: window))
                continue
            }
            let area = server.usableArea(of: window)
            guard area.width > 0, area.height > 0 else { continue }
            if let tile = window.isMaximized ? .whole : window.tile {
                window.setFrame(CWLBox(tile.frame(in: .init(area))))
                continue
            }
            let geometry = window.geometry
            let x = min(max(geometry.x, area.x), max(area.x, area.x + area.width - margin))
            let y = min(max(geometry.y, area.y), max(area.y, area.y + area.height - margin))
            if x != geometry.x || y != geometry.y {
                window.move(x: x, y: y)
            }
        }
    }

    // MARK: Requests

    func windowRequestedMove(_ window: Window, server: WindowServer) {
        guard !window.isFullscreen else { return }
        let now = Date()
        if let last = lastMoveRequest, last.window == ObjectIdentifier(window),
           now.timeIntervalSince(last.time) < doubleClickInterval {
            // A double click on a title bar the window draws zooms, as one
            // on the compositor's does.
            lastMoveRequest = nil
            windowRequestedMaximize(window, !window.isMaximized, server: server)
            return
        }
        lastMoveRequest = (ObjectIdentifier(window), now)
        beginMove(window)
    }

    /// A window being dragged by its title bar.
    private struct Drag {

        /// Where it was and is to be again if it's maximized at the end.
        var frame: CWLBox

        /// Where the pointer was first.
        var start: CGPoint?

        /// Whether it fills a part of the screen still, until it's dragged
        /// far enough to have its own size back.
        var isFilling: Bool

        /// What it would be dropped into.
        var tile: WindowTile?
    }

    private var drag: Drag?

    /// How far a window that fills a part of the screen is dragged before
    /// it comes away.
    private let detachDistance: CGFloat = 12

    private func beginMove(_ window: Window) {
        drag = Drag(frame: window.geometry, isFilling: window.isMaximized || window.tile != nil)
        window.beginMove()
    }

    func windowDragged(_ window: Window, to point: CGPoint, phase: CWLDragPhase, server: WindowServer) {
        guard var drag else { return }
        switch phase {
        case CWLDragPhaseMoved:
            let start = drag.start ?? point
            drag.start = start
            if drag.isFilling {
                guard hypot(point.x - start.x, point.y - start.y) >= detachDistance else { break }
                detach(window, from: &drag, at: point)
            }
            guard server.options[.tilesAtEdges], window.statusItemAnchor == nil else { break }
            let areas = server.areas(at: point)
            let tile = WindowTile(x: point.x, y: point.y, in: .init(areas.screen))
            if tile != drag.tile {
                drag.tile = tile
                server.showDropArea(tile.map { CWLBox($0.frame(in: .init(areas.usable))) })
            }
        case CWLDragPhaseDropped where !drag.isFilling && drag.tile != nil:
            self.drag = nil
            window.restoreFrame = drag.frame
            let frame = CWLBox(drag.tile!.frame(in: .init(server.areas(at: point).usable)))
            if drag.tile == .whole {
                window.setMaximized(true)
            } else {
                window.setTile(drag.tile)
            }
            window.setFrame(frame)
            return
        default:
            // One that didn't come away is where it was.
            if drag.isFilling {
                window.move(x: drag.frame.x, y: drag.frame.y)
            }
            self.drag = nil
            return
        }
        self.drag = drag
    }

    /// Gives a window that filled a part of the screen its own size back,
    /// under the pointer.
    private func detach(_ window: Window, from drag: inout Drag, at point: CGPoint) {
        let filled = drag.frame
        let own = window.restoreFrame ?? filled
        drag.isFilling = false
        drag.frame = own
        window.restoreFrame = nil
        if window.isMaximized {
            window.setMaximized(false)
        }
        window.setTile(nil)
        window.setFrame(CWLBox(WindowTile.detached(
            (Int(own.width), Int(own.height)), from: .init(filled), x: point.x, y: point.y
        )))
        // Held where the pointer is on it now.
        window.beginMove()
    }

    func windowRequestedResize(_ window: Window, edges: CWLEdges, server: WindowServer) {
        guard !window.isMaximized, !window.isFullscreen else { return }
        if window.tile != nil {
            // It has a size of its own from here.
            window.setTile(nil)
            window.restoreFrame = nil
        }
        window.beginResize(edges: edges)
    }

    func windowRequestedMaximize(_ window: Window, _ maximized: Bool, server: WindowServer) {
        guard maximized != window.isMaximized, !window.isFullscreen else { return }
        if maximized {
            if window.tile != nil {
                window.setTile(nil)
            } else {
                window.restoreFrame = window.geometry
            }
            window.setMaximized(true)
            window.setFrame(server.usableArea(of: window))
        } else {
            restore(window)
        }
    }

    func windowRequestedFullscreen(_ window: Window, _ fullscreen: Bool, server: WindowServer) {
        guard fullscreen != window.isFullscreen else { return }
        if fullscreen {
            if !window.isMaximized, window.tile == nil {
                window.restoreFrame = window.geometry
            }
            let screen = server.outputBox(of: window)
            window.setFullscreen(true)
            window.setFrame(screen)
            server.focus(window)
        } else {
            window.setFullscreen(false)
            if let tile = window.isMaximized ? .whole : window.tile {
                window.setFrame(CWLBox(tile.frame(in: .init(server.usableArea(of: window)))))
            } else if let frame = window.restoreFrame {
                window.setFrame(frame)
                window.restoreFrame = nil
            }
        }
    }

    func windowRequestedMinimize(_ window: Window, _ minimized: Bool, server: WindowServer) {
        guard minimized != window.isMinimized else { return }
        window.setMinimized(minimized)
        if minimized {
            if server.focusedWindow === window {
                focusNext(after: window, server: server)
            }
        } else {
            server.focus(window)
        }
    }

    func windowRequestedActivation(_ window: Window, server: WindowServer) {
        // A window on another space: that space comes to it.
        if window.space != server.currentSpace {
            server.showSpace(window.space)
        }
        if window.isMinimized {
            window.setMinimized(false)
        }
        server.focus(window)
    }

    // MARK: Helpers

    /// Puts a maximized window back where it was.
    private func restore(_ window: Window) {
        window.setMaximized(false)
        if let frame = window.restoreFrame {
            window.setFrame(frame)
            window.restoreFrame = nil
        }
    }

    /// Focuses the window focused before this one that's still visible, or
    /// nothing.
    private func focusNext(after window: Window, server: WindowServer) {
        if let next = server.visibleWindows.first(where: { $0 !== window }) {
            server.focus(next)
        } else {
            server.clearFocus()
        }
    }

    /// Puts a status item's window right under the item, centered on it and
    /// kept on the item's screen.
    private func place(_ window: Window, under anchor: CWLBox, server: WindowServer) {
        let frame = Self.frame(of: window.geometry, under: anchor, in: server.screenBox(containing: anchor))
        window.move(x: frame.x, y: frame.y)
    }

    /// Where a window of a size goes under a status item: centered on the
    /// item, as far as the screen's sides let it be.
    static func frame(of size: CWLBox, under anchor: CWLBox, in screen: CWLBox?) -> CWLBox {
        var x = anchor.x + (anchor.width - size.width) / 2
        let y = anchor.y + anchor.height
        if let screen {
            let margin: Int32 = 4
            x = min(x, screen.x + screen.width - size.width - margin)
            x = max(x, screen.x + margin)
        }
        return CWLBox(x: x, y: y, width: size.width, height: size.height)
    }

    private func place(_ window: Window, in area: CWLBox) {
        let size = window.geometry
        var x = area.x + margin + cascadeIndex * cascadeStep
        var y = area.y + margin + cascadeIndex * cascadeStep
        // Start the cascade again once a window would run off the area.
        if x + size.width > area.x + area.width || y + size.height > area.y + area.height {
            cascadeIndex = 0
            x = area.x + margin
            y = area.y + margin
        }
        cascadeIndex += 1
        window.move(x: x, y: y)
    }
}

extension WindowTile.Area {

    init(_ box: CWLBox) {
        self.init(x: Int(box.x), y: Int(box.y), width: Int(box.width), height: Int(box.height))
    }
}

extension CWLBox {

    init(_ area: WindowTile.Area) {
        self.init(x: Int32(area.x), y: Int32(area.y), width: Int32(area.width), height: Int32(area.height))
    }
}
