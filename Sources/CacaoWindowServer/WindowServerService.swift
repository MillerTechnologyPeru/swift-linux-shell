//
//  WindowServerService.swift
//  CacaoWindowServer
//

import CacaoShellKit
import DBus
import Foundation

/// The window server's interface to the shell on the session bus,
/// `org.pureswift.Cacao.WindowServer1`: which window has focus, for the
/// menu bar to show its menus, the session's actions, Log Out and Force
/// Quit, the keyboard's layouts, the screens, for Settings to turn and
/// scale, the kinds of pointing device, and the keys pressed for a new
/// shortcut.
///
/// The event loop keeps the main thread, so the service runs on its own.
/// `update` and `request` hand it changes, in order, and return at once.
/// Calls the shell makes come back to the main thread through `perform`,
/// which wakes the event loop.
final class WindowServerService: Sendable {

    /// What the service sends to the shell.
    private enum Event: Sendable {
        case focus(FocusedWindow?)
        case action(WindowServerActions.Action)
        case keyboard(KeyboardLayoutSelection)
        case screens([ArrangedScreen])
        case switcher(AppSwitcher)
        case pointingDevices(Set<PointingDevices.Kind>)
    }

    /// What the shell asked for.
    enum Call: Sendable {
        case logOut
        case forceQuit(appID: String)
        case selectKeyboardLayout(Int)
        /// With what's told whether it was changed.
        case changeScreen(String, ArrangedScreen.Change, reply: @Sendable (Bool) -> Void)
        /// With what's told the keys pressed, or an empty string.
        case recordShortcut(reply: @Sendable (String) -> Void)
    }

    private let events: AsyncStream<Event>.Continuation

    /// Runs a call from the shell on the main thread.
    private let perform: @Sendable (Call) -> Void

    init(perform: @escaping @Sendable (Call) -> Void) {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        events = continuation
        self.perform = perform
        Task.detached { [perform] in
            await Self.serve(stream, perform: perform)
        }
    }

    /// Tells the shell focus moved to a window, or to none.
    func update(_ window: FocusedWindow?) {
        events.yield(.focus(window))
    }

    /// Tells the shell the keyboard's layouts, or which is typed in.
    func update(_ keyboard: KeyboardLayoutSelection) {
        events.yield(.keyboard(keyboard))
    }

    /// Tells Settings the screens, as they come, go and are arranged.
    func update(_ screens: [ArrangedScreen]) {
        events.yield(.screens(screens))
    }

    /// Tells the dock the apps being switched between, or none.
    func update(_ switcher: AppSwitcher) {
        events.yield(.switcher(switcher))
    }

    /// Tells Settings the kinds of pointing device, as they come and go.
    func update(_ pointingDevices: Set<PointingDevices.Kind>) {
        events.yield(.pointingDevices(pointingDevices))
    }

    /// Asks the shell to show an action's dialog.
    func request(_ action: WindowServerActions.Action) {
        events.yield(.action(action))
    }

    private static func serve(_ events: AsyncStream<Event>, perform: @escaping @Sendable (Call) -> Void) async {
        let connection: DBusConnection
        do {
            connection = try await DBusConnection.connect(to: .session)
        } catch {
            log("No session bus, so the menu bar can't follow focus: \(error)")
            return
        }
        let current = Current()
        await connection.export(DBusExportedObject([interface(current, perform: perform)]), at: ShellDBus.windowServerPath)
        do {
            let result = try await connection.requestName(ShellDBus.windowServerName)
            if result != .primaryOwner {
                log("Another process owns \(ShellDBus.windowServerName.rawValue)")
            }
        } catch {
            log("Could not own \(ShellDBus.windowServerName.rawValue): \(error)")
        }
        for await event in events {
            do {
                switch event {
                case let .focus(window):
                    guard await current.set(window) else { continue }
                    try await connection.emit(
                        FocusedWindow.focusChangedSignal,
                        arguments: FocusedWindow.arguments(for: window)
                    )
                case let .action(action):
                    try await connection.emit(
                        WindowServerActions.actionRequestedSignal,
                        arguments: [.string(action.rawValue)]
                    )
                case let .keyboard(keyboard):
                    guard await current.set(keyboard) else { continue }
                    try await connection.emit(
                        KeyboardLayoutSelection.keyboardLayoutsChangedSignal,
                        arguments: keyboard.arguments
                    )
                case let .screens(screens):
                    guard await current.set(screens) else { continue }
                    try await connection.emit(
                        ScreenList.screensChangedSignal,
                        arguments: ScreenList.arguments(for: screens)
                    )
                case let .switcher(switcher):
                    try await connection.emit(
                        AppSwitcher.appSwitcherChangedSignal,
                        arguments: switcher.arguments
                    )
                case let .pointingDevices(kinds):
                    guard await current.set(kinds) else { continue }
                    try await connection.emit(
                        PointingDevices.pointingDevicesChangedSignal,
                        arguments: PointingDevices.arguments(for: kinds)
                    )
                }
            } catch {
                log("Could not tell the shell: \(error)")
            }
        }
    }

    /// Turns or scales a screen on the main thread, or throws when it can't
    /// be so.
    private static func changeScreen(
        _ arguments: [DBusMessageArgument],
        perform: @escaping @Sendable (Call) -> Void
    ) async throws -> [DBusMessageArgument] {
        guard let (name, change) = ScreenList.change(from: arguments) else {
            throw DBusError(name: .invalidArguments, message: "Expected a screen's name, and 0, 90, 180 or 270 degrees or a scale")
        }
        let isChanged = await withCheckedContinuation { continuation in
            perform(.changeScreen(name, change) { continuation.resume(returning: $0) })
        }
        guard isChanged else {
            throw DBusError(name: .failed, message: "The window server refused that for \(name)")
        }
        return []
    }

    private static func interface(_ current: Current, perform: @escaping @Sendable (Call) -> Void) -> DBusInterfaceImplementation {
        DBusInterfaceImplementation(
            name: ShellDBus.windowServerInterface,
            methods: [
                .init(
                    name: FocusedWindow.getFocusedWindow,
                    outputSignature: FocusedWindow.signature,
                    outputNames: FocusedWindow.argumentNames
                ) { _ in
                    FocusedWindow.arguments(for: await current.window)
                },
                .init(name: WindowServerActions.logOut) { _ in
                    perform(.logOut)
                    return []
                },
                .init(
                    name: WindowServerActions.forceQuit,
                    inputSignature: DBusSignature(rawValue: "s")!,
                    inputNames: ["app_id"]
                ) { call in
                    guard case let .string(appID)? = call.arguments.first else { return [] }
                    perform(.forceQuit(appID: appID))
                    return []
                },
                .init(
                    name: KeyboardLayoutSelection.getKeyboardLayouts,
                    outputSignature: KeyboardLayoutSelection.signature,
                    outputNames: KeyboardLayoutSelection.argumentNames
                ) { _ in
                    await current.keyboard.arguments
                },
                .init(
                    name: KeyboardLayoutSelection.selectKeyboardLayout,
                    inputSignature: DBusSignature(rawValue: "u")!,
                    inputNames: ["layout"]
                ) { call in
                    guard case let .uint32(index)? = call.arguments.first else { return [] }
                    perform(.selectKeyboardLayout(Int(index)))
                    return []
                },
                .init(
                    name: ScreenList.getScreens,
                    outputSignature: ScreenList.signature,
                    outputNames: ScreenList.argumentNames
                ) { _ in
                    ScreenList.arguments(for: await current.screens)
                },
                .init(
                    name: ScreenList.rotateScreen,
                    inputSignature: ScreenList.rotateSignature,
                    inputNames: ScreenList.rotateArgumentNames
                ) { call in
                    try await Self.changeScreen(call.arguments, perform: perform)
                },
                .init(
                    name: ScreenList.scaleScreen,
                    inputSignature: ScreenList.scaleSignature,
                    inputNames: ScreenList.scaleArgumentNames
                ) { call in
                    try await Self.changeScreen(call.arguments, perform: perform)
                },
                .init(
                    name: KeyboardShortcuts.recordShortcut,
                    outputSignature: DBusSignature(rawValue: "s")!,
                    outputNames: ["keys"]
                ) { _ in
                    let keys = await withCheckedContinuation { continuation in
                        perform(.recordShortcut { continuation.resume(returning: $0) })
                    }
                    return [.string(keys)]
                },
                .init(
                    name: PointingDevices.getPointingDevices,
                    outputSignature: PointingDevices.signature,
                    outputNames: PointingDevices.argumentNames
                ) { _ in
                    PointingDevices.arguments(for: await current.pointingDevices)
                },
            ],
            signals: [
                .init(
                    name: FocusedWindow.focusChanged,
                    signature: FocusedWindow.signature,
                    argumentNames: FocusedWindow.argumentNames
                ),
                .init(
                    name: WindowServerActions.actionRequested,
                    signature: DBusSignature(rawValue: "s")!,
                    argumentNames: ["action"]
                ),
                .init(
                    name: KeyboardLayoutSelection.keyboardLayoutsChanged,
                    signature: KeyboardLayoutSelection.signature,
                    argumentNames: KeyboardLayoutSelection.argumentNames
                ),
                .init(
                    name: ScreenList.screensChanged,
                    signature: ScreenList.signature,
                    argumentNames: ScreenList.argumentNames
                ),
                .init(
                    name: AppSwitcher.appSwitcherChanged,
                    signature: AppSwitcher.signature,
                    argumentNames: AppSwitcher.argumentNames
                ),
                .init(
                    name: PointingDevices.pointingDevicesChanged,
                    signature: PointingDevices.signature,
                    argumentNames: PointingDevices.argumentNames
                ),
            ]
        )
    }

    /// The focused window, the keyboard's layouts, the screens and the
    /// pointing devices, for the methods to answer with.
    private actor Current {

        private(set) var window: FocusedWindow?

        /// Records a change; false when it's the same as before.
        func set(_ window: FocusedWindow?) -> Bool {
            guard window != self.window else { return false }
            self.window = window
            return true
        }

        private(set) var keyboard = KeyboardLayoutSelection()

        func set(_ keyboard: KeyboardLayoutSelection) -> Bool {
            guard keyboard != self.keyboard else { return false }
            self.keyboard = keyboard
            return true
        }

        private(set) var screens: [ArrangedScreen] = []

        func set(_ screens: [ArrangedScreen]) -> Bool {
            guard screens != self.screens else { return false }
            self.screens = screens
            return true
        }

        private(set) var pointingDevices: Set<PointingDevices.Kind> = []

        func set(_ kinds: Set<PointingDevices.Kind>) -> Bool {
            guard kinds != pointingDevices else { return false }
            pointingDevices = kinds
            return true
        }
    }
}

/// Work for the main thread from other threads, run when the event loop
/// wakes (`cwl_server_wake`).
final class MainThreadQueue: @unchecked Sendable {

    private let lock = NSLock()

    private var work: [@Sendable @MainActor () -> Void] = []

    /// Wakes the event loop; set once the server exists.
    private var wake: (@Sendable () -> Void)?

    func setWake(_ wake: @escaping @Sendable () -> Void) {
        lock.lock()
        self.wake = wake
        lock.unlock()
    }

    /// Runs `body` on the main thread soon.
    func async(_ body: @escaping @Sendable @MainActor () -> Void) {
        lock.lock()
        work.append(body)
        let wake = self.wake
        lock.unlock()
        wake?()
    }

    /// Runs what's queued: on the main thread, when the event loop wakes.
    @MainActor
    func drain() {
        lock.lock()
        let pending = work
        work = []
        lock.unlock()
        for body in pending {
            body()
        }
    }
}
