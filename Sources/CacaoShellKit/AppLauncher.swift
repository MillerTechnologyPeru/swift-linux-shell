//
//  AppLauncher.swift
//  CacaoShellKit
//

import Foundation

/// Starting apps from their desktop entries, for the dock, the app grid and
/// the menu bar: the entry's command, or one of its actions', in a terminal
/// for an entry that runs in one.
public enum AppLauncher {

    /// The terminals looked for, in order, and how each is given a command:
    /// the same order as Files' (swift-linux-core-apps, `FileOpener`).
    static let terminals: [(name: String, prefix: [String])] = [
        ("x-terminal-emulator", ["-e"]),
        ("kgx", ["-e"]),
        ("gnome-terminal", ["--"]),
        ("ptyxis", ["--"]),
        ("konsole", ["-e"]),
        ("foot", []),
        ("alacritty", ["-e"]),
        ("xterm", ["-e"]),
    ]

    /// The command that starts an entry, or one of its actions: `nil` when
    /// it has none, or runs in a terminal and none is installed.
    public static func commandLine(
        for entry: DesktopEntry,
        action: DesktopEntry.Action? = nil,
        isInstalled: (String) -> Bool = { DesktopEntry.isInstalled($0) }
    ) -> [String]? {
        guard let command = action.map({ $0.commandLine }) ?? entry.commandLine else { return nil }
        guard entry.terminal else { return command }
        guard let terminal = terminals.first(where: { isInstalled($0.name) }) else { return nil }
        return [terminal.name] + terminal.prefix + command
    }

    /// Runs a command line of the user's, as their own shortcut's, with the
    /// shell.
    @discardableResult
    public static func run(command: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        do {
            try process.run()
            return true
        } catch {
            print("[Cacao] Could not run \(command): \(error)")
            return false
        }
    }

    /// Starts an entry's app, or one of its actions.
    ///
    /// - Returns: Whether it was started.
    @discardableResult
    public static func launch(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil) -> Bool {
        guard let commandLine = commandLine(for: entry, action: action) else {
            print("[Cacao] \(entry.id) has nothing to run\(entry.terminal ? ", or no terminal is installed" : "")")
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = commandLine
        do {
            try process.run()
            return true
        } catch {
            print("[Cacao] Could not launch \(entry.id): \(error)")
            return false
        }
    }
}
