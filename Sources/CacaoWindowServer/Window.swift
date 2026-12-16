//
//  Window.swift
//  CacaoWindowServer
//

import CWLRoots
import CacaoShellKit
import CacaoTokens
import DBus

/// An xdg-shell window, as the policy sees it.
@MainActor
final class Window {

    /// The shim's window. Valid until the shim reports it destroyed.
    let toplevel: OpaquePointer

    /// The window's number, as screenshots name it: never 0, and never
    /// another window's while the window server runs.
    let id: UInt32

    private static var windowCount: UInt32 = 0

    /// Whether the window is on screen.
    var isMapped = false

    /// Whether the policy has placed the window since it was first mapped.
    var isPlaced = false

    /// Orders windows by when they last had focus.
    var lastFocused: UInt64 = 0

    /// The layout typed in while the window had focus, by its place in the
    /// list, when each window has its own.
    var keyboardLayout = 0

    private(set) var isMinimized = false

    private(set) var isMaximized = false

    private(set) var isFullscreen = false

    /// The half of the screen it fills, or `nil`. One that fills all of it
    /// is maximized.
    private(set) var tile: WindowTile?

    /// Where the window was before it was tiled, maximized or made full screen,
    /// to go back to.
    var restoreFrame: CWLBox?

    /// Whether the window is on screen and not minimized.
    var isVisible: Bool {
        isMapped && !isMinimized
    }

    /// The space the window is on.
    var space: Int {
        Int(cwl_toplevel_space(toplevel))
    }

    /// Moves the window to another space.
    func setSpace(_ space: Int) {
        cwl_toplevel_set_space(toplevel, Int32(space))
    }

    /// Draws the window smaller, fitted into a box, while Exposé lasts.
    func showPreview(in box: CWLBox) {
        cwl_toplevel_show_preview(toplevel, box)
    }

    /// Hides the window while Exposé lasts.
    func hideForExpose() {
        cwl_toplevel_hide_for_expose(toplevel)
    }

    init(toplevel: OpaquePointer) {
        self.toplevel = toplevel
        Window.windowCount = Window.windowCount == .max ? 1 : Window.windowCount + 1
        id = Window.windowCount
    }

    var title: String? {
        cwl_toplevel_title(toplevel).map { String(cString: $0) }
    }

    /// The Wayland app_id, which the dock matches to a desktop entry.
    var appID: String? {
        cwl_toplevel_app_id(toplevel).map { String(cString: $0) }
    }

    /// Where the window's menus are on the session bus, from the appmenu
    /// protocol.
    var appMenu: (service: String, path: String)? {
        guard let service = cwl_toplevel_appmenu_service(toplevel),
              let path = cwl_toplevel_appmenu_path(toplevel)
        else {
            return nil
        }
        return (String(cString: service), String(cString: path))
    }

    /// The rectangle of the status item the window opens under, in the
    /// layout, if an app made it its status item's window.
    var statusItemAnchor: CWLBox? {
        var anchor = CWLBox()
        return cwl_toplevel_status_item_anchor(toplevel, &anchor) ? anchor : nil
    }

    /// What the shell is told when the window has focus.
    var focusedWindow: FocusedWindow {
        let menu = appMenu.flatMap { menu in
            DBusBusName(rawValue: menu.service).flatMap { service in
                DBusObjectPath(rawValue: menu.path).map { FocusedWindow.Menu(service: service, path: $0) }
            }
        }
        return FocusedWindow(appID: appID ?? "", title: title ?? "", menu: menu)
    }

        /// The window's position in the layout and its size.
    var geometry: CWLBox {
        cwl_toplevel_geometry(toplevel)
    }

    func move(x: Int32, y: Int32) {
        cwl_toplevel_set_position(toplevel, x, y)
    }

    func resize(width: Int32, height: Int32) {
        cwl_toplevel_set_size(toplevel, width, height)
    }

    func close() {
        cwl_toplevel_close(toplevel)
    }

    /// Moves the window to a frame: its position and its size.
    func setFrame(_ frame: CWLBox) {
        move(x: frame.x, y: frame.y)
        resize(width: frame.width, height: frame.height)
    }

    func setMinimized(_ minimized: Bool) {
        isMinimized = minimized
        cwl_toplevel_set_minimized(toplevel, minimized)
    }

    func setMaximized(_ maximized: Bool) {
        isMaximized = maximized
        cwl_toplevel_set_maximized(toplevel, maximized)
        updateTitleBar()
    }

    /// Has the window know it fills half of the screen, or doesn't.
    func setTile(_ tile: WindowTile?) {
        self.tile = tile
        let edges: CWLEdges? = switch tile {
        case .left: CWLEdgeLeft
        case .right: CWLEdgeRight
        case .whole, nil: nil
        }
        cwl_toplevel_set_tiled(toplevel, edges.map { $0.rawValue | CWLEdgeTop.rawValue | CWLEdgeBottom.rawValue } ?? 0)
    }

    /// Puts the window over the whole output, or back. A fullscreen window
    /// has no title bar, so set the frame after this.
    func setFullscreen(_ fullscreen: Bool) {
        isFullscreen = fullscreen
        cwl_toplevel_set_fullscreen(toplevel, fullscreen)
        updateTitleBar()
    }

    // MARK: Title bar

    /// Whether the window has keyboard focus, as its title bar shows.
    var isActive = false {
        didSet {
            if isActive != oldValue {
                updateTitleBar()
            }
        }
    }

    /// The window button the pointer went down on in the title bar the
    /// compositor draws.
    var pressedTitleBarButton: WindowButtonLayout.Button? {
        didSet {
            if pressedTitleBarButton != oldValue {
                updateTitleBar()
            }
        }
    }

    /// What of the window buttons in that title bar the pointer is over.
    var titleBarHover = TitleBar.Hover() {
        didSet {
            if titleBarHover != oldValue {
                updateTitleBar()
            }
        }
    }

    /// The title bar as last drawn, or nil when the window has none.
    private(set) var titleBar: TitleBar?

    /// Whether the compositor draws the window's title bar: it asked for
    /// server-side decorations, and isn't fullscreen.
    var hasTitleBar: Bool {
        titleBar != nil
    }

    /// Draws the title bar again if anything it shows changed, or with
    /// `redraw` when its style did; adds it if the window came to want one,
    /// or takes it away.
    func updateTitleBar(redraw: Bool = false) {
        guard isMapped, !isFullscreen, cwl_toplevel_wants_title_bar(toplevel) else {
            if titleBar != nil {
                titleBar = nil
                cwl_toplevel_set_title_bar(toplevel, nil, 0, 0, 0, 0, 0)
            }
            return
        }
        let bar = TitleBar(
            width: Int(geometry.width),
            title: title ?? appID ?? "",
            isActive: isActive,
            isMaximized: isMaximized,
            pressedButton: pressedTitleBarButton,
            hover: titleBarHover,
            scale: TitleBar.screenScale
        )
        guard redraw || bar != titleBar, let image = bar.draw() else { return }
        titleBar = bar
        image.data.withUnsafeBytes { pixels in
            cwl_toplevel_set_title_bar(
                toplevel, pixels.baseAddress, Int32(image.width), Int32(image.height), Int32(image.bytesPerRow),
                Int32(bar.width), Int32(TitleBar.height)
            )
        }
    }

    /// Moves the window with the pointer until the button is released.
    func beginMove() {
        cwl_toplevel_begin_move(toplevel)
    }

    /// Resizes the window with the pointer from some edges.
    func beginResize(edges: CWLEdges) {
        cwl_toplevel_begin_resize(toplevel, edges)
    }

    private static var focusSerial: UInt64 = 0

    static func nextFocusSerial() -> UInt64 {
        focusSerial += 1
        return focusSerial
    }
}
