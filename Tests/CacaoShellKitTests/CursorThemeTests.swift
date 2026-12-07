//
//  CursorThemeTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct CursorThemeTests {

    @Test func defaultSearchPath() {
        let path = CursorTheme.searchPath(environment: ["HOME": "/home/me"])
        #expect(path == [
            "/home/me/.local/share/icons",
            "/home/me/.icons",
            "/usr/share/icons",
            "/usr/share/pixmaps",
            "/home/me/.cursors",
            "/usr/share/cursors/xorg-x11",
        ])
        let moved = CursorTheme.searchPath(environment: ["HOME": "/home/me", "XDG_DATA_HOME": "/data"])
        #expect(moved.first == "/data/icons")
    }

    @Test func searchPathFromTheSession() {
        let path = CursorTheme.searchPath(environment: [
            "HOME": "/home/me",
            "XDG_DATA_HOME": "/data",
            "XCURSOR_PATH": "~/.icons:/usr/local/share/icons:~",
        ])
        #expect(path == ["/home/me/.icons", "/usr/local/share/icons", "/home/me"])
    }

    @Test func installedThemesHaveCursors() {
        let folders: Set<String> = ["/usr/share/icons/Adwaita/cursors", "/home/me/.icons/Cacao/cursors", "/usr/share/icons/hicolor"]
        let environment = ["HOME": "/home/me"]
        func installed(_ name: String) -> Bool {
            CursorTheme.isInstalled(name, environment: environment) { folders.contains($0) }
        }
        #expect(installed("Adwaita"))
        #expect(installed("Cacao"))
        // An icon theme with no cursors.
        #expect(!installed("hicolor"))
        #expect(!installed("Missing"))
        #expect(!installed(""))
        #expect(!installed("../icons/Adwaita"))
        #expect(!installed(".."))
    }

    @Test func settingsThemeWhenInstalled() {
        let folders: Set<String> = ["/usr/share/icons/Adwaita/cursors"]
        let environment = ["HOME": "/home/me", "XCURSOR_THEME": "Cacao", "XCURSOR_SIZE": "32"]
        func resolved(_ theme: String?, _ size: Int32?, _ environment: [String: String]) -> (theme: String?, size: UInt32) {
            CursorTheme.resolved(theme: theme, size: size, environment: environment) { folders.contains($0) }
        }
        #expect(resolved("Adwaita", 48, environment) == ("Adwaita", 48))
        // A theme that isn't installed leaves the session's.
        #expect(resolved("Missing", 48, environment) == ("Cacao", 48))
        #expect(resolved(nil, nil, environment) == ("Cacao", 32))
        // A size no theme has leaves the session's, and then the usual one.
        #expect(resolved("Adwaita", 0, environment) == ("Adwaita", 32))
        #expect(resolved("Adwaita", 4096, ["HOME": "/home/me", "XCURSOR_SIZE": "big"]) == ("Adwaita", 24))
        #expect(resolved("Missing", nil, ["HOME": "/home/me", "XCURSOR_THEME": ""]) == (nil, 24))
    }
}
