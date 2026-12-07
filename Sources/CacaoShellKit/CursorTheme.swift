//
//  CursorTheme.swift
//  CacaoShellKit
//

import Foundation

/// Where cursor themes are, so a theme the settings name is used only when
/// it's there: asked for a theme that isn't, wlroots draws its own few
/// built-in cursors rather than the system's default theme.
public enum CursorTheme {

    /// The folders themes are looked for in, in order: `XCURSOR_PATH`, or
    /// the user's and the system's icon folders as wlroots lists them.
    public static func searchPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        let home = environment["HOME"] ?? NSHomeDirectory()
        func expanded(_ folder: Substring) -> String {
            folder == "~" || folder.hasPrefix("~/") ? home + folder.dropFirst() : String(folder)
        }
        if let path = environment["XCURSOR_PATH"], !path.isEmpty {
            return path.split(separator: ":").map(expanded)
        }
        let dataHome = environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.local/share"
        return [
            dataHome + "/icons",
            home + "/.icons",
            "/usr/share/icons",
            "/usr/share/pixmaps",
            home + "/.cursors",
            "/usr/share/cursors/xorg-x11",
        ]
    }

    /// Whether a theme has cursors of its own in one of the folders.
    public static func isInstalled(
        _ name: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isDirectory: (String) -> Bool = CursorTheme.isDirectory
    ) -> Bool {
        // A name is one folder's name, never a path.
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return false }
        return searchPath(environment: environment).contains { isDirectory($0 + "/" + name + "/cursors") }
    }

    public static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The theme and the size to draw cursors with: the settings' theme
    /// when it's installed, and otherwise the session's (`XCURSOR_THEME`),
    /// or `nil` for the system's default. The size is the settings', or the
    /// session's (`XCURSOR_SIZE`), or 24.
    public static func resolved(
        theme: String?,
        size: Int32?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isDirectory: (String) -> Bool = CursorTheme.isDirectory
    ) -> (theme: String?, size: UInt32) {
        let sessionTheme = environment["XCURSOR_THEME"].flatMap { $0.isEmpty ? nil : $0 }
        let installed = theme.flatMap { isInstalled($0, environment: environment, isDirectory: isDirectory) ? $0 : nil }
        let sizes: ClosedRange<Int32> = 8...512
        let sessionSize = environment["XCURSOR_SIZE"].flatMap { Int32($0) }
        let chosenSize = [size, sessionSize].compactMap { $0 }.first { sizes.contains($0) } ?? 24
        return (installed ?? sessionTheme, UInt32(chosenSize))
    }
}
