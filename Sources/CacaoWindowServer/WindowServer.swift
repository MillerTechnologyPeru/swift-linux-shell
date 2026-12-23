//
//  WindowServer.swift
//  CacaoWindowServer
//

import CWLRoots
import CacaoDBus
import CacaoShellKit
import CacaoTokens
import DBus
import Foundation

/// The compositor: the wlroots shim with window policy in Swift.
///
/// The shim reports windows and input through C callbacks, which arrive on
/// the main thread while `run()` is in the event loop. Each is handed to the
/// policy for the screen's form factor.
@MainActor
final class WindowServer {

    private var server: OpaquePointer?

    private var windows = [OpaquePointer: Window]()

    /// Decides placement, focus and stacking.
    let policy: any WindowPolicy

    /// The area left for windows by the menu bar and the dock.
    private(set) var usableArea = CWLBox()

    /// The window with keyboard focus.
    private(set) var focusedWindow: Window? {
        didSet {
            // Title bars show which window has focus.
            if oldValue !== focusedWindow {
                oldValue?.isActive = false
                focusedWindow?.isActive = true
            }
        }
    }

    /// Work other threads hand the main thread, such as the shell's calls.
    nonisolated let mainQueue = MainThreadQueue()

    /// Tells the shell which window has focus, and asks it for dialogs.
    private let service: WindowServerService

    init(policy: any WindowPolicy) {
        self.policy = policy
        let queue = mainQueue
        service = WindowServerService { call in
            queue.async {
                WindowServer.current?.perform(call)
            }
        }
        WindowServer.current = self
    }

    /// The running window server, for work from other threads.
    private static weak var current: WindowServer?

    /// Creates the display and backend and opens the Wayland socket.
    ///
    /// - Returns: The socket name, which clients find in `WAYLAND_DISPLAY`.
    func start() throws(WindowServerError) -> String {
        var callbacks = CWLServerCallbacks()
        callbacks.context = Unmanaged.passUnretained(self).toOpaque()
        callbacks.toplevel_mapped = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelMapped($1) }
        }
        callbacks.toplevel_unmapped = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelUnmapped($1) }
        }
        callbacks.toplevel_destroyed = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelDestroyed($1) }
        }
        callbacks.toplevel_changed = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelChanged($1) }
        }
        callbacks.toplevel_appmenu_changed = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelAppMenuChanged($1) }
        }
        callbacks.toplevel_status_item_changed = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelStatusItemChanged($1) }
        }
        callbacks.toplevel_clicked = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { $0.toplevelClicked($1) }
        }
        callbacks.usable_area_changed = { context, area in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let context = unsafeContext
                Unmanaged<WindowServer>.fromOpaque(context).takeUnretainedValue().usableAreaChanged(area)
            }
        }
        callbacks.modifiers_changed = { context, modifiers in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                server.policy.modifiersChanged(modifiers, server: server)
            }
        }
        callbacks.pointer_kinds_changed = { context, kinds in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                server.service.update(Set<PointingDevices.Kind>(bits: kinds))
            }
        }
        callbacks.screens_changed = { context, arranged in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let context = unsafeContext
                Unmanaged<WindowServer>.fromOpaque(context).takeUnretainedValue().screensChanged(arranged: arranged)
            }
        }
        callbacks.new_screen_scale = { _, screen in
            let name = screen.name.map { String(cString: $0) } ?? ""
            let screen = ArrangedScreen(screen, name: name)
            let scale = screen.automaticScale
            log("Screen \(name) is \(screen.pixelWidth)×\(screen.pixelHeight), \(screen.physicalWidth)×\(screen.physicalHeight) mm, at ×\(scale)")
            return Float(scale)
        }
        callbacks.lock_screen_gone = { context in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                // Nothing but a lock screen can be reached while locked,
                // so the shell starts another.
                log("The lock screen went away; asking for another")
                server.requestShellAction(.lockScreen)
            }
        }
        callbacks.idle = { context in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue().idle()
            }
        }
        callbacks.idle_ended = { context in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue().idleEnded()
            }
        }
        callbacks.hot_corner = { context in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                if server.options[.hasHotCorner] {
                    server.policy.hotCorner(server: server)
                }
            }
        }
        callbacks.toplevel_dragged = { context, toplevel, x, y, phase in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                guard let window = server.windows[toplevel] else { return }
                server.policy.windowDragged(window, to: CGPoint(x: x, y: y), phase: phase, server: server)
            }
        }
        callbacks.key_shortcut = { context, modifiers, keysym in
            guard let context else { return false }
            nonisolated(unsafe) let unsafeContext = context
            return MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                let shortcut = Shortcut(keysym: keysym, modifiers: modifiers)
                // Locked, only the computer's own keys work, such as those
                // for the volume.
                if server.isLocked {
                    return server.policy.hardwareKey(shortcut, server: server)
                }
                return server.recorded(shortcut) || server.policy.hardwareKey(shortcut, server: server)
                    || server.policy.shortcut(shortcut, server: server)
            }
        }
        callbacks.expose_requested = { context, mode, appID in
            guard let context else { return }
            let appID = appID.map { String(cString: $0) }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let context = unsafeContext
                let server = Unmanaged<WindowServer>.fromOpaque(context).takeUnretainedValue()
                server.exposeRequested(DockProtocol.ExposeMode(rawValue: mode.rawValue) ?? .allWindows, appID: appID)
            }
        }

        callbacks.toplevel_requested_move = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedMove($0, server: server) }
            }
        }
        callbacks.toplevel_requested_resize = { context, toplevel, edges in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedResize($0, edges: edges, server: server) }
            }
        }
        callbacks.toplevel_requested_maximize = { context, toplevel, maximized in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedMaximize($0, maximized, server: server) }
            }
        }
        callbacks.toplevel_requested_fullscreen = { context, toplevel, fullscreen in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedFullscreen($0, fullscreen, server: server) }
            }
        }
        callbacks.toplevel_requested_minimize = { context, toplevel, minimized in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedMinimize($0, minimized, server: server) }
            }
        }
        callbacks.toplevel_requested_activation = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { server.policy.windowRequestedActivation($0, server: server) }
            }
        }
        callbacks.woken = { context in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue().mainQueue.drain()
            }
        }
        callbacks.expose_window_chosen = { context, toplevel in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            nonisolated(unsafe) let unsafeToplevel = toplevel
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                let window = unsafeToplevel.flatMap { server.windows[$0] }
                server.policy.exposeChose(window, server: server)
            }
        }
        callbacks.keyboard_layout_changed = { context, index in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue().keyboardLayoutChanged(Int(index))
            }
        }
        callbacks.expose_key = { context, keysym in
            guard let context else { return }
            nonisolated(unsafe) let unsafeContext = context
            MainActor.assumeIsolated {
                let server = Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue()
                server.policy.exposeKey(keysym, server: server)
            }
        }
        callbacks.app_id_for_window = { _, process, appID in
            // The dock and the menu bar know a Flatpak's window by its
            // desktop entry, whatever the program inside calls itself.
            guard let appID, let flatpak = FlatpakApp.id(ofProcess: process) else { return nil }
            return FlatpakApp.desktopID(ofFlatpak: flatpak, appID: String(cString: appID)).flatMap { strdup($0) }
        }
        callbacks.toplevel_title_bar_changed = { context, toplevel in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.windows[toplevel]?.updateTitleBar()
            }
        }
        callbacks.toplevel_title_bar_button = { context, toplevel, x, y, pressed in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { window in
                    let point = CGPoint(x: x, y: y)
                    if pressed {
                        server.policy.windowTitleBarPressed(window, at: point, server: server)
                    } else {
                        server.policy.windowTitleBarReleased(window, at: point, server: server)
                    }
                }
            }
        }
        callbacks.toplevel_title_bar_hover = { context, toplevel, x, y, inside in
            WindowServer.dispatch(context, toplevel) { server, toplevel in
                server.request(toplevel) { window in
                    window.titleBarHover = inside
                        ? TitleBar.hover(at: CGPoint(x: x, y: y), width: Int(window.geometry.width)) : TitleBar.Hover()
                }
            }
        }

        guard let server = cwl_server_create(callbacks) else {
            throw .backend
        }
        self.server = server
        nonisolated(unsafe) let wakeServer = server
        mainQueue.setWake {
            cwl_server_wake(wakeServer)
        }
        guard let socket = cwl_server_start(server) else {
            throw .socket
        }
        return String(cString: socket)
    }

    /// Runs the event loop until `terminate()`.
    func run() {
        guard let server else { return }
        cwl_server_run(server)
    }

    func terminate() {
        guard let server else { return }
        cwl_server_terminate(server)
    }

    /// Disconnects every client and frees the server.
    func shutDown() {
        guard let server else { return }
        cwl_server_destroy(server)
        self.server = nil
        windows.removeAll()
        focusedWindow = nil
    }

    // MARK: Actions for the policy

    /// Raises a window, activates it and gives it keyboard focus.
    func focus(_ window: Window) {
        cwl_toplevel_focus(window.toplevel)
        guard focusedWindow !== window else { return }
        focusedWindow = window
        focusChanged()
    }

    /// Whether the window server runs the session on a VT.
    var hasSeatSession: Bool {
        server.map(cwl_server_has_seat_session) ?? false
    }

    // MARK: Appearance

    /// Hears the settings portal's changes for as long as the server runs.
    private var appearanceObserver: PortalAppearanceObserver?

    /// Follows the desktop's appearance from the settings portal, as Cacao
    /// apps do, and draws title bars in it: light or dark, the accent and
    /// contrast, and the window buttons' layout.
    func followAppearance() {
        updateFrameLine()
        let queue = mainQueue
        Task.detached {
            let started = await PortalAppearanceObserver.start { appearance in
                queue.async {
                    WindowServer.current?.appearanceChanged(appearance)
                }
            }
            guard let started else {
                log("No session bus, so title bars keep the default appearance")
                return
            }
            let observer = started.observer
            queue.async {
                WindowServer.current?.appearanceObserver = observer
                WindowServer.current?.appearanceChanged(started.appearance)
            }
        }
    }

    // MARK: Settings

    /// Follows the settings the window server acts on itself, from the
    /// settings portal: the desktop's effects (window shadows, for now),
    /// the cursor theme and its size, and the keyboard's layouts and key
    /// repeat. Until they're read, effects take the machine's default, and
    /// cursors and the keyboard layout are the session's.
    func followSettings() {
        if let server {
            cwl_server_set_effects(server, AppearanceSettings.defaultEffects)
            cwl_server_set_blurs(server, options[.blursBackground])
        }
        let queue = mainQueue
        Task.detached {
            guard let connection = try? await DBusConnection.connect(to: .session) else { return }
            // Heard from before the first read, so no change is missed.
            let changes = try? await connection.signals(
                interface: ShellDBus.portalSettingsInterface,
                member: DBusMember(rawValue: "SettingChanged")!,
                path: ShellDBus.portalPath
            )
            var settings = WindowServerSettings()
            var read = Set<WindowServerSettings.Part>()
            for (namespace, key) in WindowServerSettings.keys {
                if let value = await Self.readSetting(namespace, key, on: connection),
                   let part = settings.take(value, namespace: namespace, key: key) {
                    read.insert(part)
                }
            }
            queue.async { [settings, read] in
                // In the order they're listed, whatever order they were read in.
                for part in WindowServerSettings.Part.allCases where read.contains(part) {
                    WindowServer.current?.apply(part, of: settings)
                }
            }
            guard let changes else { return }
            for await message in changes {
                guard message.arguments.count == 3,
                      case let .string(namespace) = message.arguments[0],
                      case let .string(key) = message.arguments[1],
                      let value = PortalValue(message.arguments[2]),
                      let part = settings.take(value, namespace: namespace, key: key)
                else { continue }
                queue.async { [settings] in
                    WindowServer.current?.apply(part, of: settings)
                }
            }
        }
    }

    private func apply(_ part: WindowServerSettings.Part, of settings: WindowServerSettings) {
        switch part {
        case .effects:
            if let effects = settings.effects {
                setEffects(effects)
            }
        case .cursor:
            setCursorTheme(settings.cursorTheme, size: settings.cursorSize)
        case .keymap:
            setKeymap(settings.keymapNames, layouts: settings.usableKeyboardLayouts)
        case .layoutPerWindow:
            hasLayoutPerWindow = settings.keyboardLayoutPerWindow ?? false
            focusedWindow?.keyboardLayout = keyboardLayouts.index
        case .keyRepeat:
            setKeyRepeat(settings.keyRepeat)
        case .pointers:
            setPointers(settings.pointers)
        case .shortcuts:
            shortcuts = ShortcutTable(settings.shortcuts)
        case .idle:
            screenOffDelay = settings.screenOffDelay
            locksWhenIdle = settings.locksWithScreenOff
            updateIdleSchedule()
        case .options:
            let old = options
            options = settings.options
            nightLight.follow(NightLight(options))
            updateIdleSchedule()
            if let server {
                cwl_server_set_dock_hides(server, options[.hidesDock])
                cwl_server_set_blurs(server, options[.blursBackground])
            }
            if SpaceRules(old) != SpaceRules(options) {
                policy.spacesChanged(server: self)
            }
        }
    }

    /// The options it acts on, such as how windows tile and spaces come.
    private(set) var options = DesktopOptions()

    /// Whether the session is locked.
    var isLocked: Bool {
        server.map(cwl_server_is_locked) ?? false
    }

    // MARK: Shortcuts

    /// What the keys do, by the settings.
    private(set) var shortcuts = ShortcutTable(KeyboardShortcuts())

    /// Who asked for keys to be recorded, while the user hasn't pressed them.
    private var recording: (id: Int, reply: @Sendable (String) -> Void)?

    private var recordings = 0

    /// How long the user has to press keys.
    private static let recordingTime = Duration.seconds(20)

    /// Takes the next keys pressed and replies with them, for Settings to
    /// make them a shortcut's. Any asked for before gets none.
    private func recordShortcut(reply: @escaping @Sendable (String) -> Void) {
        endRecording(with: "")
        guard let server else { return reply("") }
        recordings += 1
        let id = recordings
        recording = (id, reply)
        cwl_server_set_offers_every_key(server, true)
        let queue = mainQueue
        Task.detached {
            try? await Task.sleep(for: Self.recordingTime)
            queue.async {
                guard let server = WindowServer.current, server.recording?.id == id else { return }
                server.endRecording(with: "")
            }
        }
    }

    private func endRecording(with keys: String) {
        guard let recording else { return }
        self.recording = nil
        if let server {
            cwl_server_set_offers_every_key(server, false)
        }
        recording.reply(keys)
    }

    /// Takes a key while keys are recorded: every one, so none does what
    /// it's for meanwhile.
    private func recorded(_ shortcut: Shortcut) -> Bool {
        guard recording != nil else { return false }
        if shortcut.keysym == Shortcut.escape, shortcut.combination.isEmpty {
            endRecording(with: "")
        } else if let keys = shortcut.keys {
            endRecording(with: keys.description)
        }
        return true
    }

    /// Has mice, touchpads and pointing sticks work as the settings say.
    private func setPointers(_ pointers: PointerSettings) {
        guard let server else { return }
        cwl_server_set_pointers(
            server,
            CWLPointerSettings(
                speed: pointers.mouseSpeed,
                acceleration: pointers.mouseAcceleration,
                scrollsNaturally: pointers.mouseScrollsNaturally,
                isLeftHanded: pointers.primaryButtonIsRight
            ),
            CWLPointerSettings(touchpad: pointers),
            // Its buttons are in reach of either hand, so they don't change.
            CWLPointerSettings(
                speed: pointers.pointingStickSpeed,
                acceleration: pointers.pointingStickAcceleration,
                scrollsNaturally: false,
                isLeftHanded: false
            )
        )
    }

    private func setEffects(_ effects: Bool) {
        guard let server else { return }
        log("Effects \(effects ? "on" : "off")")
        cwl_server_set_effects(server, effects)
    }

    /// The cursor theme and size last given to the server, or `nil` while
    /// they're still the session's.
    private var cursorTheme: (theme: String?, size: UInt32)?

    /// Draws cursors from the settings' theme at the settings' size. A
    /// theme that isn't installed leaves the session's.
    private func setCursorTheme(_ name: String?, size: Int32?) {
        guard let server else { return }
        let resolved = CursorTheme.resolved(theme: name, size: size)
        if let name, resolved.theme != name {
            log("The cursor theme \(name) isn't installed")
        }
        // The server starts with the session's, so those aren't loaded again.
        let current = cursorTheme ?? CursorTheme.resolved(theme: nil, size: nil)
        guard resolved != current else { return }
        cursorTheme = resolved
        log("Cursor theme \(resolved.theme ?? "default") at \(resolved.size)")
        cwl_server_set_cursor_theme(server, resolved.theme, resolved.size)
    }

    /// The names the keyboards' keymap was last made from: the session's
    /// until the settings name layouts or options.
    private var keymapNames = KeymapNames()

    /// The settings' layouts, which the keymap has, and the one typed in.
    private var keyboardLayouts = KeyboardLayoutSelection() {
        didSet {
            guard keyboardLayouts != oldValue else { return }
            service.update(keyboardLayouts)
            focusedWindow?.keyboardLayout = keyboardLayouts.index
        }
    }

    /// Types in another of the keymap's layouts, for the menu bar.
    func selectKeyboardLayout(_ index: Int) {
        guard let server, keyboardLayouts.layouts.indices.contains(index), index != keyboardLayouts.index else { return }
        cwl_server_set_keyboard_layout(server, UInt32(index))
        keyboardLayouts.index = index
        log("Typing in \(keyboardLayouts.layouts[index].sourceID)")
    }

    /// Types in the layout after this one, for the shortcut. False when
    /// there's no other, and the key is the app's.
    func selectNextKeyboardLayout() -> Bool {
        guard let next = keyboardLayouts.next else { return false }
        selectKeyboardLayout(next)
        return true
    }

    /// A keyboard changed layout itself, as an XKB option's keys do.
    private func keyboardLayoutChanged(_ index: Int) {
        guard keyboardLayouts.layouts.indices.contains(index) else { return }
        keyboardLayouts.index = index
    }

    /// Whether each window has its own layout: going to a window goes back
    /// to the one last used in it, or the first.
    private var hasLayoutPerWindow = false

    private func setKeymap(_ names: KeymapNames, layouts: [KeyboardLayout]) {
        guard let server, names != keymapNames else { return }
        let description = [names.layout ?? "the session's", names.variant.flatMap { $0.allSatisfy { $0 == "," } ? nil : "variant \($0)" }, names.options.map { "options \($0)" }]
            .compactMap { $0 }
            .joined(separator: ", ")
        guard cwl_server_set_keymap(server, names.layout, names.variant, names.options) else {
            log("No keymap can be made from the keyboard layout \(description)")
            return
        }
        keymapNames = names
        // A new keymap starts at its first layout.
        keyboardLayouts = KeyboardLayoutSelection(layouts: layouts)
        for window in windows.values {
            window.keyboardLayout = 0
        }
        log("Keyboard layout \(description)")
    }

    /// Seconds without input until the screens turn off: never, until the
    /// settings are read.
    private var screenOffDelay: UInt32 = 0

    /// Whether the screen locks then.
    private var locksWhenIdle = false

    /// Whether the computer runs from its battery.
    private var isOnBattery = false

    /// What's done as no one is there, and how much of it was.
    private var idleSchedule = IdleSchedule()

    private var idleStepsDone = 0

    /// How dark the screens are for a while before they turn off.
    private static let dimming = 0.6

    private func updateIdleSchedule() {
        let schedule = IdleSchedule(options: options, screenOffDelay: screenOffDelay, isOnBattery: isOnBattery)
        guard let server, schedule != idleSchedule else { return }
        idleSchedule = schedule
        idleStepsDone = 0
        let steps = schedule.steps.map { "\($0.step) after \($0.after) s" }.joined(separator: ", ")
        log("Idle\(isOnBattery ? " on the battery" : ""): \(steps.isEmpty ? "nothing" : steps)")
        cwl_server_set_dimming(server, 0)
        cwl_server_set_idle_timeout(server, schedule.steps.first?.after ?? 0)
    }

    /// No one has been at the keyboard or the pointer for a while: the next
    /// step is taken, and the one after it waited for. When the screens turn
    /// off, the shell starts the lock screen if the settings say to and the
    /// session isn't locked already; it's there when they come back on.
    private func idle() {
        guard let server, idleSchedule.steps.indices.contains(idleStepsDone) else { return }
        let (after, step) = idleSchedule.steps[idleStepsDone]
        idleStepsDone += 1
        if idleSchedule.steps.indices.contains(idleStepsDone) {
            cwl_server_wait_idle(server, idleSchedule.steps[idleStepsDone].after - after)
        }
        switch step {
        case .dim:
            cwl_server_set_dimming(server, Self.dimming)
        case .screensOff:
            if locksWhenIdle, !isLocked {
                log("Idle; locking the screen")
                requestShellAction(.lockScreen)
            }
            cwl_server_set_screens_on(server, false)
        case .sleep:
            log("Idle; going to sleep")
            requestShellAction(.sleep)
        }
    }

    private func idleEnded() {
        idleStepsDone = 0
        if let server {
            cwl_server_set_dimming(server, 0)
        }
    }

    /// Follows what the system says of the computer's power: whether it
    /// runs from its battery, and when it wakes, which turns the screens on
    /// as a key would.
    func followPower() {
        let queue = mainQueue
        Task.detached {
            guard let system = try? await DBusConnection.connect(to: .system) else { return }
            if let wakes = try? await system.signals(
                interface: ShellDBus.loginManagerInterface,
                member: DBusMember(rawValue: "PrepareForSleep")!,
                path: ShellDBus.loginManagerPath
            ) {
                Task.detached {
                    for await message in wakes where message.arguments.first == .boolean(false) {
                        queue.async {
                            guard let server = WindowServer.current?.server else { return }
                            cwl_server_note_activity(server)
                        }
                    }
                }
            }
            let power = ObjectProperties(
                connection: system,
                service: ShellDBus.upowerName,
                path: ShellDBus.upowerPath,
                interface: ShellDBus.upowerInterface
            )
            guard let updates = try? await power.start() else { return }
            for await properties in updates {
                let isOnBattery = properties?["OnBattery"] == .boolean(true)
                queue.async {
                    guard let server = WindowServer.current, server.isOnBattery != isOnBattery else { return }
                    server.isOnBattery = isOnBattery
                    server.updateIdleSchedule()
                }
            }
        }
    }

    // MARK: Dragging

    /// Shows where the window being dragged would go, or nothing.
    func showDropArea(_ area: CWLBox?) {
        guard let server else { return }
        let accent = TitleBar.tokens.selection.background
        cwl_server_show_drop_area(server, area ?? CWLBox(), Double(accent.red), Double(accent.green), Double(accent.blue), 0.3)
    }

    /// How keys repeat, as last given to the server: its own default at
    /// first.
    private var keyRepeat = KeyRepeat(rate: 25, delay: 600)

    private func setKeyRepeat(_ keyRepeat: KeyRepeat) {
        guard let server, keyRepeat != self.keyRepeat else { return }
        self.keyRepeat = keyRepeat
        log("Key repeat \(keyRepeat.rate) a second after \(keyRepeat.delay) ms")
        cwl_server_set_key_repeat(server, keyRepeat.rate, keyRepeat.delay)
    }

    /// A setting through the portal: `ReadOne`, or `Read` from older
    /// portals.
    private nonisolated static func readSetting(
        _ namespace: String,
        _ key: String,
        on connection: DBusConnection
    ) async -> PortalValue? {
        for method in ["ReadOne", "Read"] {
            if let reply = try? await connection.callMethod(
                destination: ShellDBus.portalName,
                path: ShellDBus.portalPath,
                interface: ShellDBus.portalSettingsInterface,
                method: DBusMember(rawValue: method)!,
                arguments: [.string(namespace), .string(key)]
            ), let value = reply.first.flatMap(PortalValue.init) {
                return value
            }
        }
        return nil
    }

    /// The line around the frames drawn here, as Cacao has it around its own.
    private func updateFrameLine() {
        guard let server else { return }
        let color = TitleBar.tokens.window.border
        cwl_server_set_frame_line(server, color.red, color.green, color.blue, color.opacity)
    }

    private func appearanceChanged(_ appearance: Appearance) {
        let tokens = StyleTokens(appearance: appearance)
        let layout = appearance.buttonLayout ?? .standard
        guard tokens != TitleBar.tokens || layout != TitleBar.layout else { return }
        TitleBar.tokens = tokens
        TitleBar.layout = layout
        updateFrameLine()
        for window in windows.values {
            window.updateTitleBar(redraw: true)
        }
    }

    /// Ends the session: the event loop stops, and apps lose their windows
    /// with the display.
    func logOut() {
        log("Logging out")
        terminate()
    }

    /// Ends every window's app with an `app_id` at once.
    func forceQuit(appID: String) {
        let targets = windows.values.filter { $0.appID == appID }
        guard !targets.isEmpty else { return }
        log("Force quitting \(appID)")
        for window in targets {
            cwl_toplevel_kill(window.toplevel)
        }
    }

    /// Asks the shell to show an action's dialog, such as Log Out….
    func requestShellAction(_ action: WindowServerActions.Action) {
        service.request(action)
    }

    /// Has the dock show the apps being switched between, or none once
    /// it's over.
    func showAppSwitcher(_ switcher: AppSwitcher) {
        service.update(switcher)
    }

    /// A call from the shell, on the main thread.
    private func perform(_ call: WindowServerService.Call) {
        switch call {
        case .logOut:
            logOut()
        case let .forceQuit(appID):
            forceQuit(appID: appID)
        case let .selectKeyboardLayout(index):
            selectKeyboardLayout(index)
        case let .changeScreens(request, reply):
            reply(changeScreens(request))
        case let .recordShortcut(reply):
            recordShortcut(reply: reply)
        case let .captureScreens(withPointer, reply):
            captureScreens(withPointer: withPointer, reply: reply)
        case let .listWindows(reply):
            reply(windowsForScreenshots)
        case let .captureWindow(id, reply):
            reply(captureWindow(id))
        case let .copyPicture(png, reply):
            reply(server.map { server in
                png.withUnsafeBytes { cwl_server_set_clipboard(server, "image/png", $0.baseAddress, $0.count) }
            } ?? false)
        }
    }

    /// Focuses nothing, as when the last window goes away.
    func clearFocus() {
        if let server {
            cwl_server_clear_focus(server)
        }
        guard focusedWindow != nil else { return }
        focusedWindow = nil
        focusChanged()
    }

    /// Every mapped window, most recently focused first.
    var mappedWindows: [Window] {
        windows.values.filter(\.isMapped).sorted { $0.lastFocused > $1.lastFocused }
    }

    /// The mapped windows that aren't minimized, most recently focused first.
    var visibleWindows: [Window] {
        let space = currentSpace
        return mappedWindows.filter { $0.isVisible && $0.space == space }
    }

    // MARK: Spaces

    /// How many spaces there are.
    var spaceCount: Int {
        SpaceRules(options).count(used: mappedWindows.map(\.space), current: currentSpace)
    }

    /// The space shown.
    var currentSpace: Int {
        server.map { Int(cwl_server_current_space($0)) } ?? 0
    }

    /// Shows another space, sliding to it when effects are on.
    func showSpace(_ space: Int) {
        guard let server, space != currentSpace else { return }
        log("Space \(space + 1)")
        cwl_server_show_space(server, Int32(space))
    }

    /// The X server's display for X11 apps, or nil where they can't run.
    var xDisplay: String? {
        server.flatMap { cwl_server_x_display($0) }.map { String(cString: $0) }
    }

    /// The whole of the screen a window is on, for full-screen windows:
    /// the screen its middle is on, or the nearest to it.
    func outputBox(of window: Window) -> CWLBox {
        let middle = Self.middle(of: window.geometry)
        return server.map { cwl_server_output_box_at($0, middle.x, middle.y) } ?? CWLBox()
    }

    /// The whole of the screen a point is on, and what of it windows have.
    func areas(at point: CGPoint) -> (screen: CWLBox, usable: CWLBox) {
        guard let server else { return (CWLBox(), CWLBox()) }
        let x = Int32(point.x.rounded(.down)), y = Int32(point.y.rounded(.down))
        return (cwl_server_output_box_at(server, x, y), cwl_server_usable_area_at(server, x, y))
    }

    /// The area left for windows on the screen a window is on.
    func usableArea(of window: Window) -> CWLBox {
        let middle = Self.middle(of: window.geometry)
        return server.map { cwl_server_usable_area_at($0, middle.x, middle.y) } ?? usableArea
    }

    /// The area left for windows on the screen the pointer is on, where new
    /// windows open.
    var pointerUsableArea: CWLBox {
        server.map(cwl_server_pointer_usable_area) ?? usableArea
    }

    private static func middle(of box: CWLBox) -> (x: Int32, y: Int32) {
        (box.x + box.width / 2, box.y + box.height / 2)
    }

    /// Hands a request for a known, mapped window to the policy.
    fileprivate func request(_ toplevel: OpaquePointer, _ body: (Window) -> Void) {
        guard let window = windows[toplevel], window.isMapped else { return }
        body(window)
    }

    // MARK: Callbacks

    nonisolated private static func dispatch(
        _ context: UnsafeMutableRawPointer?,
        _ toplevel: OpaquePointer?,
        _ body: @MainActor (WindowServer, OpaquePointer) -> Void
    ) {
        guard let context, let toplevel else { return }
        // The shim calls back on the main thread, from inside
        // wl_display_run, so the pointers never cross threads.
        nonisolated(unsafe) let unsafeContext = context
        nonisolated(unsafe) let unsafeToplevel = toplevel
        MainActor.assumeIsolated {
            body(Unmanaged<WindowServer>.fromOpaque(unsafeContext).takeUnretainedValue(), unsafeToplevel)
        }
    }

    private func window(for toplevel: OpaquePointer) -> Window {
        if let window = windows[toplevel] {
            return window
        }
        let window = Window(toplevel: toplevel)
        windows[toplevel] = window
        return window
    }

    private func toplevelMapped(_ toplevel: OpaquePointer) {
        let window = window(for: toplevel)
        window.isMapped = true
        policy.windowMapped(window, server: self)
    }

    private func toplevelUnmapped(_ toplevel: OpaquePointer) {
        guard let window = windows[toplevel] else { return }
        window.isMapped = false
        // Its title bar goes with it.
        window.updateTitleBar()
        let wasFocused = focusedWindow === window
        if wasFocused {
            focusedWindow = nil
        }
        policy.windowUnmapped(window, server: self)
        if wasFocused, focusedWindow == nil {
            // The policy focused no other window.
            focusChanged()
        }
    }

    private func toplevelDestroyed(_ toplevel: OpaquePointer) {
        guard let window = windows.removeValue(forKey: toplevel) else { return }
        window.isMapped = false
        if focusedWindow === window {
            focusedWindow = nil
            policy.windowUnmapped(window, server: self)
            if focusedWindow == nil {
                focusChanged()
            }
        }
    }

    private func toplevelChanged(_ toplevel: OpaquePointer) {
        guard let window = windows[toplevel] else { return }
        // The title bar shows the title.
        window.updateTitleBar()
        if window === focusedWindow {
            focusChanged()
        }
    }

    private func toplevelAppMenuChanged(_ toplevel: OpaquePointer) {
        guard let window = windows[toplevel], window === focusedWindow else { return }
        focusChanged()
    }

    private func toplevelStatusItemChanged(_ toplevel: OpaquePointer) {
        guard let window = windows[toplevel] else { return }
        policy.windowStatusItemChanged(window, server: self)
    }

    private func toplevelClicked(_ toplevel: OpaquePointer) {
        guard let window = windows[toplevel], window.isMapped else { return }
        policy.windowClicked(window, server: self)
    }

    private func usableAreaChanged(_ area: CWLBox) {
        usableArea = area
        log("Usable area: \(area.width)×\(area.height) at \(area.x),\(area.y)")
        policy.usableAreaChanged(area, server: self)
    }

    // MARK: Screens

    /// The screens as they're arranged, the one with the menu bar and the
    /// dock first, and those that are off or show the same as another last.
    var screens: [ArrangedScreen] {
        guard let server else { return [] }
        return (0 ..< cwl_server_screen_count(server)).compactMap { index in
            let screen = cwl_server_screen_at(server, index)
            guard let name = screen.name else { return nil }
            var arranged = ArrangedScreen(screen, name: String(cString: name))
            arranged.isPrimary = index == 0
            arranged.modes = (0 ..< cwl_server_screen_mode_count(server, index)).map { mode in
                let mode = cwl_server_screen_mode_at(server, index, mode)
                return ScreenMode(width: Int(mode.width), height: Int(mode.height), refresh: Int(mode.refresh), isPreferred: mode.preferred)
            }
            return arranged
        }
    }

    /// Arranges the screens as asked, and keeps the arrangement. False when
    /// they can't be so, and then they're as they were.
    func changeScreens(_ request: ScreenList.Request) -> Bool {
        let before = screens
        guard let changed = request.applied(to: before) else { return false }
        guard changed != before else { return true }
        guard place(changed.map(\.placement)) else {
            log("Could not arrange the screens: \(request)")
            _ = place(before.map(\.placement))
            return false
        }
        screensChanged(arranged: true)
        return true
    }

    /// Arranges the screens. False when one can't be as asked.
    private func place(_ placements: [ScreenPlacement]) -> Bool {
        guard let server else { return false }
        cwl_server_begin_arranging_screens(server)
        defer { cwl_server_end_arranging_screens(server) }
        var isPlaced = true
        // Those that show another come after it, and those that go off once
        // there's another on.
        let shown = placements.filter { $0.isOn != false && $0.mirrored == nil }
        let mirroring = placements.filter { $0.isOn != false && $0.mirrored != nil }
        for screen in shown + mirroring + placements.filter({ $0.isOn == false }) {
            isPlaced = screen.withShim { cwl_server_place_screen(server, $0) } && isPlaced
        }
        if let primary = shown.first(where: { $0.isPrimary == true }) {
            cwl_server_set_primary_screen(server, primary.name)
        }
        return isPlaced
    }

    /// Warms the screens in the evening.
    private lazy var nightLight = NightLightKeeper(queue: mainQueue) { [weak self] red, green, blue in
        guard let server = self?.server else { return }
        cwl_server_set_tint(server, red, green, blue)
    }

    /// The screen a rectangle of the layout is on, by its middle: its box.
    func screenBox(containing box: CWLBox) -> CWLBox? {
        guard let server else { return nil }
        let middle = Self.middle(of: box)
        let boxes = (0 ..< cwl_server_screen_count(server)).map { cwl_server_screen_at(server, $0) }
            .filter { $0.on && $0.mirrored == nil }.map(\.box)
        return boxes.first { screen in
            middle.x >= screen.x && middle.x < screen.x + screen.width && middle.y >= screen.y && middle.y < screen.y + screen.height
        } ?? boxes.first
    }

    /// An app arranged the screens, which is kept for the next time these
    /// screens are the ones there are. Or a screen came or went, and what
    /// was kept for the ones there are now is put back, or with nothing kept
    /// each is on, side by side.
    private func screensChanged(arranged: Bool) {
        defer {
            let screens = screens
            service.update(screens)
            updateTitleBarScale(screens)
        }
        let arrangedScreens = screens
        let screens = arrangedScreens.map(\.placement)
        guard !screens.isEmpty else { return }
        if arranged {
            var arrangements = ScreenArrangements.load() ?? ScreenArrangements()
            guard arrangements.placements(for: screens.map(\.name)) != screens else { return }
            arrangements.keep(screens)
            log("Screens arranged: " + screens.map(\.description).joined(separator: ", "))
            do {
                try arrangements.save()
            } catch {
                log("Could not save the screens' arrangement: \(error)")
            }
        } else if let kept = ScreenArrangements.kept(for: screens), kept != screens {
            let isPlaced = place(kept)
            log("Screens put back\(isPlaced ? "" : ", but for some"): " + kept.map(\.description).joined(separator: ", "))
        } else if ScreenArrangements.kept(for: screens) == nil {
            let sideBySide = ArrangedScreen.sideBySide(arrangedScreens)
            if sideBySide != arrangedScreens {
                _ = place(sideBySide.map(\.placement))
            }
        }
    }

    /// Draws the title bars at the largest scale the screens have.
    private func updateTitleBarScale(_ screens: [ArrangedScreen]) {
        let scale = screens.filter(\.isShown).map(\.scale).max() ?? 1
        guard scale != TitleBar.screenScale else { return }
        TitleBar.screenScale = scale
        for window in mappedWindows {
            window.updateTitleBar()
        }
    }

    private func exposeRequested(_ mode: DockProtocol.ExposeMode, appID: String?) {
        policy.expose(mode, appID: appID, server: self)
    }

    // MARK: Screenshots

    /// The windows showing, frontmost first, for a screenshot of one.
    private var windowsForScreenshots: [ScreenCapture.Window] {
        visibleWindows.map { window in
            let frame = window.geometry
            return ScreenCapture.Window(
                id: window.id,
                appID: window.appID ?? "",
                title: window.title ?? "",
                frame: ScreenCapture.Frame(x: Int(frame.x), y: Int(frame.y), width: Int(frame.width), height: Int(frame.height))
            )
        }
    }

    /// A picture of a window, by its number, or of the focused one for 0,
    /// as many pixels a point as the screen it's mostly on has.
    private func captureWindow(_ id: UInt32) -> ScreenCapture.Picture? {
        guard let window = id == 0 ? focusedWindow : windows.values.first(where: { $0.id == id && $0.isMapped }) else {
            return nil
        }
        let frame = window.geometry
        let center = (x: Int(frame.x) + Int(frame.width) / 2, y: Int(frame.y) + Int(frame.height) / 2)
        let shown = screens.filter(\.isShown)
        let screen = shown.first { screen in
            (screen.x ..< screen.x + screen.width).contains(center.x) && (screen.y ..< screen.y + screen.height).contains(center.y)
        } ?? shown.first
        let picture = cwl_toplevel_picture(window.toplevel, Float(screen?.scale ?? 1))
        guard let pixels = picture.pixels else { return nil }
        defer { free(pixels) }
        do {
            return try ScreenCapture.write(
                UnsafeRawBufferPointer(start: pixels, count: Int(picture.stride) * Int(picture.height)),
                width: Int(picture.width),
                height: Int(picture.height),
                bytesPerRow: Int(picture.stride)
            )
        } catch {
            log("Could not hand over a window's picture: \(error)")
            return nil
        }
    }

    /// Takes a picture of every screen windows are on, each at its next
    /// frame, and replies with those taken.
    private func captureScreens(withPointer: Bool, reply: @escaping @Sendable ([ScreenCapture.Screen]) -> Void) {
        guard let server else { return reply([]) }
        let shown = screens.filter(\.isShown)
        let gathering = ScreenPictures(count: shown.count, reply: reply)
        for (index, screen) in shown.enumerated() {
            let frame = ScreenCapture.Frame(x: screen.x, y: screen.y, width: screen.width, height: screen.height)
            let taking = ScreenPictures.Taking { picture in
                gathering.taken(index, picture.map { ScreenCapture.Screen(name: screen.name, frame: frame, picture: $0) })
            }
            let context = Unmanaged.passRetained(taking).toOpaque()
            let isStarted = screen.name.withCString { name in
                cwl_server_capture_screen(server, name, withPointer, { context, picture in
                    guard let context else { return }
                    nonisolated(unsafe) let unsafeContext = context
                    MainActor.assumeIsolated {
                        Unmanaged<ScreenPictures.Taking>.fromOpaque(unsafeContext).takeRetainedValue().taken(picture)
                    }
                }, context)
            }
            if !isStarted {
                Unmanaged<ScreenPictures.Taking>.fromOpaque(context).release()
                gathering.taken(index, nil)
            }
        }
    }

    // MARK: Exposé

    /// Whether Exposé is showing.
    var isExposing: Bool {
        server.map(cwl_server_expose_active) ?? false
    }

    /// Starts Exposé: place windows with `Window.showPreview(in:)`, and
    /// hide the rest with `Window.hideForExpose()`.
    func beginExpose() {
        guard let server else { return }
        cwl_server_begin_expose(server)
    }

    /// Ends Exposé, moving the windows back.
    func endExpose() {
        guard let server else { return }
        cwl_server_end_expose(server)
    }

    /// Tells the shell, for the menu bar to show the window's menus.
    private func focusChanged() {
        guard let window = focusedWindow else {
            log("Focus: none")
            service.update(nil)
            return
        }
        window.lastFocused = Window.nextFocusSerial()
        if hasLayoutPerWindow {
            selectKeyboardLayout(window.keyboardLayout)
        }
        let menu = window.appMenu.map { "\($0.service) \($0.path)" } ?? "no exported menu"
        log("Focus: \(window.appID ?? "unknown app") \"\(window.title ?? "")\", \(menu)")
        service.update(window.focusedWindow)
    }
}

enum WindowServerError: Error, CustomStringConvertible {

    /// No backend, renderer or allocator could be created.
    case backend

    /// The Wayland socket could not be opened, or the backend did not start.
    case socket

    var description: String {
        switch self {
        case .backend:
            return "Could not create the wlroots backend, renderer and allocator"
        case .socket:
            return "Could not open a Wayland socket or start the backend"
        }
    }
}

func log(_ message: String) {
    // Standard error, which is unbuffered, so lines survive the process being killed.
    FileHandle.standardError.write(Data("[CacaoWindowServer] \(message)\n".utf8))
}

private extension ArrangedScreen {

    /// A screen as the shim tells it.
    init(_ screen: CWLScreen, name: String) {
        self.init(
            name: name,
            model: [screen.make, screen.model].compactMap { $0.map { String(cString: $0) } }.joined(separator: " "),
            x: Int(screen.box.x),
            y: Int(screen.box.y),
            pixelWidth: Int(screen.pixel_width),
            pixelHeight: Int(screen.pixel_height),
            physicalWidth: Int(screen.physical_width),
            physicalHeight: Int(screen.physical_height),
            scale: Double(screen.scale),
            transform: Int(screen.transform),
            panelTransform: Int(screen.panel_transform),
            refresh: Int(screen.refresh),
            isOn: screen.on,
            mirrored: screen.mirrored.map { String(cString: $0) },
            variableRefresh: !screen.has_variable_refresh ? .unavailable : screen.variable_refresh ? .on : .off,
            canBeTinted: screen.can_be_tinted
        )
    }
}

private extension ScreenPlacement {

    /// Calls `body` with it as the shim takes it.
    func withShim<Result>(_ body: (CWLScreenPlacement) -> Result) -> Result {
        name.withCString { name in
            func call(_ mirrored: UnsafePointer<CChar>?) -> Result {
                var placement = CWLScreenPlacement()
                placement.name = name
                placement.x = Int32(x)
                placement.y = Int32(y)
                placement.scale = Float(scale)
                placement.transform = Int32(transform ?? 0)
                placement.mode = CWLScreenMode(
                    width: Int32(mode?.width ?? 0), height: Int32(mode?.height ?? 0), refresh: Int32(mode?.refresh ?? 0), preferred: false
                )
                placement.on = isOn ?? true
                placement.mirrored = mirrored
                placement.variable_refresh = variableRefresh ?? false
                return body(placement)
            }
            return mirrored.map { $0.withCString { call($0) } } ?? call(nil)
        }
    }
}

/// The screens' pictures as they're taken, to reply with once they all
/// are.
@MainActor
private final class ScreenPictures {

    /// One screen's picture being taken: the shim's context for it.
    final class Taking {

        private let handOver: (ScreenCapture.Picture?) -> Void

        init(_ handOver: @escaping (ScreenCapture.Picture?) -> Void) {
            self.handOver = handOver
        }

        /// Hands the picture over in a file, and frees its pixels.
        func taken(_ picture: CWLPicture) {
            guard let pixels = picture.pixels else { return handOver(nil) }
            defer { free(pixels) }
            handOver(try? ScreenCapture.write(
                UnsafeRawBufferPointer(start: pixels, count: Int(picture.stride) * Int(picture.height)),
                width: Int(picture.width),
                height: Int(picture.height),
                bytesPerRow: Int(picture.stride)
            ))
        }
    }

    private var pictures: [ScreenCapture.Screen?]

    private var left: Int

    private let reply: @Sendable ([ScreenCapture.Screen]) -> Void

    init(count: Int, reply: @escaping @Sendable ([ScreenCapture.Screen]) -> Void) {
        pictures = Array(repeating: nil, count: count)
        left = count
        self.reply = reply
        if count == 0 {
            reply([])
        }
    }

    func taken(_ index: Int, _ screen: ScreenCapture.Screen?) {
        pictures[index] = screen
        left -= 1
        if left == 0 {
            reply(pictures.compactMap { $0 })
        }
    }
}
