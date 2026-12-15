//
//  WindowServerActions.swift
//  CacaoShellKit
//

import DBus

/// The session's actions on the window server's interface,
/// `org.pureswift.Cacao.WindowServer1`, beside the focused window
/// (`FocusedWindow`).
///
/// The window server takes the Mac's shortcuts for them. Those that ask
/// first, Log Out… and Force Quit…, it hands to the shell with the
/// `ActionRequested` signal, and the menu bar shows the dialog. The
/// keyboard's volume keys go the same way. The menu
/// bar then calls `LogOut` or `ForceQuit`, as its own system menu does.
public enum WindowServerActions {

    /// Ends the session: the window server quits, and apps lose their
    /// windows with the display. No arguments.
    public static let logOut = DBusMember(rawValue: "LogOut")!

    /// Ends an app at once: `s app_id`.
    public static let forceQuit = DBusMember(rawValue: "ForceQuit")!

    /// The window server asks the shell to show an action's dialog: `s`,
    /// an `Action`'s raw value.
    public static let actionRequested = DBusMember(rawValue: "ActionRequested")!

    public static let actionRequestedSignal = DBusMessage.Signal(
        path: ShellDBus.windowServerPath,
        interface: ShellDBus.windowServerInterface,
        name: actionRequested
    )

    /// What the shell is asked to show.
    public enum Action: String, Sendable, CaseIterable {

        /// The Log Out… dialog, for Shift-Command-Q.
        case logOut = "log-out"

        /// The Force Quit window, for Option-Command-Escape.
        case forceQuit = "force-quit"

        /// The lock screen, for Control-Command-Q. The menu bar starts
        /// it, as its own system menu does.
        case lockScreen = "lock-screen"

        /// The keyboard's volume keys: louder, quieter, and mute or sound
        /// again. The menu bar changes the volume, having the sound
        /// server's connection.
        case volumeUp = "volume-up"
        case volumeDown = "volume-down"
        case volumeMute = "volume-mute"

        /// Its keys for the screen's brightness and its own light's.
        case brightnessUp = "brightness-up"
        case brightnessDown = "brightness-down"
        case keyboardBrightnessUp = "keyboard-brightness-up"
        case keyboardBrightnessDown = "keyboard-brightness-down"
        case keyboardLight = "keyboard-light"

        /// The computer's power button, which does what the settings say,
        /// and sleeping, for the sleep key or no one being there.
        case powerButton = "power-button"
        case sleep

        /// Every app, in the dock's grid, for Command-Space. The dock
        /// opens it, or closes it when it's open.
        case showApps = "show-apps"
    }
}
