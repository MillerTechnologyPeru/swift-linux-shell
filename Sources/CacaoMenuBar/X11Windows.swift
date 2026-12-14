//
//  X11Windows.swift
//  CacaoMenuBar
//

#if os(Linux)
import Foundation
import Glibc

/// The X11 window manager's list of windows and which has focus, for the
/// menu bar on an X11 session, where the compositor has no window list:
/// `_NET_CLIENT_LIST` and `_NET_ACTIVE_WINDOW` on the root window, as EWMH
/// window managers keep them, and each window's class as its app's ID, as
/// SDL, GTK and Qt set it to the Wayland `app_id`. A window that names its
/// menu with KDE's `_KDE_NET_WM_APPMENU_*` properties gives the address.
///
/// Xlib is opened at run time, so the menu bar doesn't link it.
@MainActor
final class X11Windows {

    /// A window of the list.
    struct Window: Equatable {
        var appID: String?
        var menu: (service: String, path: String)?

        static func == (lhs: Window, rhs: Window) -> Bool {
            lhs.appID == rhs.appID && lhs.menu?.service == rhs.menu?.service && lhs.menu?.path == rhs.menu?.path
        }
    }

    /// The windows, by X11 window ID.
    private(set) var windows = [UInt32: Window]()

    /// The window with focus, if one of the list has it.
    private(set) var activeWindow: UInt32?

    private let xlib: Xlib
    private let display: OpaquePointer
    private let root: UInt

    /// Connects to the X server SDL uses, when it uses one and the window
    /// manager keeps a window list.
    init?() {
        guard ProcessInfo.processInfo.environment["DISPLAY"] != nil,
              let xlib = Xlib.shared, let display = xlib.openDisplay(nil) else { return nil }
        self.xlib = xlib
        self.display = display
        root = xlib.defaultRootWindow(display)
        // Property changes on the root window: the list and focus.
        _ = xlib.selectInput(display, root, Xlib.propertyChangeMask)
        refresh()
    }

    /// Reads the events that came, and the list again if there were any.
    /// Returns whether anything changed.
    func poll() -> Bool {
        var changed = false
        var event = [Int](repeating: 0, count: 24)
        while xlib.pending(display) > 0 {
            _ = event.withUnsafeMutableBytes { xlib.nextEvent(display, $0.baseAddress) }
            changed = true
        }
        guard changed else { return false }
        let before = (windows, activeWindow)
        refresh()
        return before.0 != windows || before.1 != activeWindow
    }

    /// Asks the window manager to close a window, as its close button does.
    func close(_ window: UInt32) {
        var event = [Int](repeating: 0, count: 24)
        event.withUnsafeMutableBytes { bytes in
            let base = bytes.baseAddress!
            // XClientMessageEvent: type, serial, send_event, display, window,
            // message_type, format, then the data as longs.
            let long = MemoryLayout<Int>.size
            base.storeBytes(of: Int32(33), as: Int32.self)               // ClientMessage
            base.storeBytes(of: 1, toByteOffset: long * 2, as: Int32.self) // send_event
            base.storeBytes(of: UInt(window), toByteOffset: long * 4, as: UInt.self)
            base.storeBytes(of: atom("_NET_CLOSE_WINDOW"), toByteOffset: long * 5, as: UInt.self)
            base.storeBytes(of: Int32(32), toByteOffset: long * 6, as: Int32.self)
            base.storeBytes(of: 0, toByteOffset: long * 7, as: Int.self)   // time
            base.storeBytes(of: 2, toByteOffset: long * 8, as: Int.self)   // from a pager
            _ = xlib.sendEvent(display, root, 0, Xlib.substructureRedirectMask | Xlib.substructureNotifyMask, base)
        }
        _ = xlib.flush(display)
    }

    private func refresh() {
        let list = property(root, "_NET_CLIENT_LIST").map(longs) ?? []
        var windows = [UInt32: Window]()
        for id in list {
            let window = UInt32(truncatingIfNeeded: id)
            if let known = self.windows[window] {
                windows[window] = known
                continue
            }
            // Panels, docks and desktops, this bar among them, aren't apps.
            if isShell(UInt(id)) { continue }
            windows[window] = Window(appID: appID(of: UInt(id)), menu: menu(of: UInt(id)))
        }
        self.windows = windows
        let active = property(root, "_NET_ACTIVE_WINDOW").map(longs)?.first.map { UInt32(truncatingIfNeeded: $0) }
        activeWindow = active.flatMap { windows[$0] != nil ? $0 : nil }
    }

    /// Whether the window is a dock or a desktop.
    private func isShell(_ window: UInt) -> Bool {
        let types = property(window, "_NET_WM_WINDOW_TYPE").map(longs) ?? []
        let shell = [atom("_NET_WM_WINDOW_TYPE_DOCK"), atom("_NET_WM_WINDOW_TYPE_DESKTOP")]
        return types.contains { shell.contains(UInt(bitPattern: $0)) }
    }

    /// The window's class, the second string of `WM_CLASS`, else its
    /// instance.
    private func appID(of window: UInt) -> String? {
        guard let data = property(window, "WM_CLASS") else { return nil }
        let strings = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        return strings.last { !$0.isEmpty }
    }

    private func menu(of window: UInt) -> (service: String, path: String)? {
        guard let service = property(window, "_KDE_NET_WM_APPMENU_SERVICE_NAME").map(text),
              let path = property(window, "_KDE_NET_WM_APPMENU_OBJECT_PATH").map(text),
              !service.isEmpty, !path.isEmpty else { return nil }
        return (service, path)
    }

    private func text(_ data: [UInt8]) -> String {
        String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// A property's 32-bit values, which Xlib gives as longs.
    private func longs(_ data: [UInt8]) -> [Int] {
        data.withUnsafeBytes { Array($0.bindMemory(to: Int.self)) }
    }

    private var atoms = [String: UInt]()

    private func atom(_ name: String) -> UInt {
        if let atom = atoms[name] { return atom }
        let atom = xlib.internAtom(display, name, 0)
        atoms[name] = atom
        return atom
    }

    /// A property's value, of any type: bytes for 8-bit properties, longs
    /// for 32-bit ones.
    private func property(_ window: UInt, _ name: String) -> [UInt8]? {
        var type: UInt = 0
        var format: Int32 = 0
        var count: UInt = 0
        var after: UInt = 0
        var value: UnsafeMutablePointer<UInt8>?
        let status = xlib.getWindowProperty(display, window, atom(name), 0, 4096, 0, 0 /* AnyPropertyType */,
                                            &type, &format, &count, &after, &value)
        guard status == 0, let value else { return nil }
        defer { _ = xlib.free(value) }
        guard type != 0, count > 0 else { return nil }
        let size = format == 32 ? MemoryLayout<Int>.size : Int(format / 8)
        return Array(UnsafeBufferPointer(start: value, count: Int(count) * size))
    }
}

/// The Xlib functions the window list needs, from libX11.
@MainActor
private final class Xlib {

    static let propertyChangeMask = 1 << 22
    static let substructureNotifyMask = 1 << 19
    static let substructureRedirectMask = 1 << 20

    typealias OpenDisplay = @convention(c) (UnsafePointer<CChar>?) -> OpaquePointer?
    typealias DefaultRootWindow = @convention(c) (OpaquePointer?) -> UInt
    typealias SelectInput = @convention(c) (OpaquePointer?, UInt, Int) -> Int32
    typealias Pending = @convention(c) (OpaquePointer?) -> Int32
    typealias NextEvent = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Int32
    typealias InternAtom = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32) -> UInt
    typealias GetWindowProperty = @convention(c) (OpaquePointer?, UInt, UInt, Int, Int, Int32, UInt,
                                                  UnsafeMutablePointer<UInt>?, UnsafeMutablePointer<Int32>?,
                                                  UnsafeMutablePointer<UInt>?, UnsafeMutablePointer<UInt>?,
                                                  UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?) -> Int32
    typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    typealias SendEvent = @convention(c) (OpaquePointer?, UInt, Int32, Int, UnsafeMutableRawPointer?) -> Int32
    typealias Flush = @convention(c) (OpaquePointer?) -> Int32

    let openDisplay: OpenDisplay
    let defaultRootWindow: DefaultRootWindow
    let selectInput: SelectInput
    let pending: Pending
    let nextEvent: NextEvent
    let internAtom: InternAtom
    let getWindowProperty: GetWindowProperty
    let free: Free
    let sendEvent: SendEvent
    let flush: Flush

    static let shared: Xlib? = {
        guard let library = dlopen("libX11.so.6", RTLD_NOW | RTLD_GLOBAL) else { return nil }
        func function<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        guard let openDisplay = function("XOpenDisplay", as: OpenDisplay.self),
              let defaultRootWindow = function("XDefaultRootWindow", as: DefaultRootWindow.self),
              let selectInput = function("XSelectInput", as: SelectInput.self),
              let pending = function("XPending", as: Pending.self),
              let nextEvent = function("XNextEvent", as: NextEvent.self),
              let internAtom = function("XInternAtom", as: InternAtom.self),
              let getWindowProperty = function("XGetWindowProperty", as: GetWindowProperty.self),
              let free = function("XFree", as: Free.self),
              let sendEvent = function("XSendEvent", as: SendEvent.self),
              let flush = function("XFlush", as: Flush.self)
        else { return nil }
        return Xlib(openDisplay: openDisplay, defaultRootWindow: defaultRootWindow, selectInput: selectInput,
                    pending: pending, nextEvent: nextEvent, internAtom: internAtom,
                    getWindowProperty: getWindowProperty, free: free, sendEvent: sendEvent, flush: flush)
    }()

    private init(openDisplay: @escaping OpenDisplay, defaultRootWindow: @escaping DefaultRootWindow,
                 selectInput: @escaping SelectInput, pending: @escaping Pending, nextEvent: @escaping NextEvent,
                 internAtom: @escaping InternAtom, getWindowProperty: @escaping GetWindowProperty,
                 free: @escaping Free, sendEvent: @escaping SendEvent, flush: @escaping Flush) {
        self.openDisplay = openDisplay
        self.defaultRootWindow = defaultRootWindow
        self.selectInput = selectInput
        self.pending = pending
        self.nextEvent = nextEvent
        self.internAtom = internAtom
        self.getWindowProperty = getWindowProperty
        self.free = free
        self.sendEvent = sendEvent
        self.flush = flush
    }
}
#endif
