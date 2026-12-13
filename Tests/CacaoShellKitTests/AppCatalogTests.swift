//
//  AppCatalogTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

/// The catalog read again as entries come and go: inotify, so on Linux.
@MainActor
@Suite struct AppCatalogTests {

    /// A folder for a test, removed after it.
    final class Folder {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AppCatalogTests-\(UUID().uuidString)")

        deinit { try? FileManager.default.removeItem(at: url) }

        func write(_ name: String, in folder: String, contents: String) throws {
            let directory = url.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    static func entry(_ name: String, extra: String = "") -> String {
        "[Desktop Entry]\nType=Application\nName=\(name)\nExec=\(name.lowercased())\n\(extra)"
    }

    /// Waits for the catalog to have some names, for up to five seconds.
    func waitFor(_ names: [String], in catalog: AppCatalog) async -> Bool {
        for _ in 0..<100 {
            if catalog.shown.map(\.name) == names { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return catalog.shown.map(\.name) == names
    }

    @Test func readsTheFolders() throws {
        let folder = Folder()
        try folder.write("a.desktop", in: "user/applications", contents: Self.entry("Zebra"))
        try folder.write("a.desktop", in: "system/applications", contents: Self.entry("Shadowed"))
        try folder.write("b.desktop", in: "system/applications", contents: Self.entry("Apple"))
        try folder.write("c.desktop", in: "system/applications", contents: Self.entry("Quiet", extra: "NoDisplay=true"))
        let catalog = AppCatalog(directories: [
            folder.url.appendingPathComponent("user/applications"),
            folder.url.appendingPathComponent("system/applications"),
        ], desktops: ["Cacao"])
        #expect(catalog.shown.map(\.name) == ["Apple", "Zebra"])
        // NoDisplay entries are still there for naming running apps.
        #expect(catalog.entries.map(\.name) == ["Apple", "Quiet", "Zebra"])
        #expect(catalog.entry(id: "c")?.name == "Quiet")
        #expect(catalog.search("zeb").map(\.id) == ["a"])
    }

    #if os(Linux)

    @Test func followsEntriesAddedRemovedAndReplaced() async throws {
        let folder = Folder()
        try folder.write("a.desktop", in: "applications", contents: Self.entry("Apple"))
        let catalog = AppCatalog(directories: [folder.url.appendingPathComponent("applications")], desktops: ["Cacao"], delay: 0.05)
        var changes = 0
        let observation = catalog.observe { changes += 1 }

        try folder.write("b.desktop", in: "applications", contents: Self.entry("Banana"))
        #expect(await waitFor(["Apple", "Banana"], in: catalog))

        try folder.write("b.desktop", in: "applications", contents: Self.entry("Blueberry"))
        #expect(await waitFor(["Apple", "Blueberry"], in: catalog))

        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("applications/a.desktop"))
        #expect(await waitFor(["Blueberry"], in: catalog))

        // An entry in a folder below.
        try folder.write("c.desktop", in: "applications/vendor", contents: Self.entry("Cherry"))
        #expect(await waitFor(["Blueberry", "Cherry"], in: catalog))
        #expect(catalog.entry(id: "vendor-c") != nil)
        #expect(changes >= 4)
        observation.cancel()
    }

    @Test func followsAFolderMadeLater() async throws {
        let folder = Folder()
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        // As Flatpak's exports before its first app: three folders down.
        let exports = folder.url.appendingPathComponent("flatpak/exports/share/applications")
        let catalog = AppCatalog(directories: [exports], desktops: ["Cacao"], delay: 0.05)
        #expect(catalog.shown.isEmpty)

        try folder.write("org.example.App.desktop", in: "flatpak/exports/share/applications", contents: Self.entry("Flat"))
        #expect(await waitFor(["Flat"], in: catalog))
    }

    @Test func followsAFolderThroughALink() async throws {
        // As /var/lib/linux-app, a link to /data/apps, whose hidden exports
        // are made by the first install.
        let folder = Folder()
        let apps = folder.url.appendingPathComponent("data/apps")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let link = folder.url.appendingPathComponent("var/lib/linux-app")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: apps)
        let catalog = AppCatalog(directories: [link.appendingPathComponent(".exports/share/applications")], desktops: ["Cacao"], delay: 0.05)

        try folder.write("org.example.Guest.desktop", in: "data/apps/.exports/share/applications", contents: Self.entry("Guest"))
        #expect(await waitFor(["Guest"], in: catalog))
    }

    @Test func manyChangesAreOneReload() async throws {
        let folder = Folder()
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("applications"), withIntermediateDirectories: true)
        let catalog = AppCatalog(directories: [folder.url.appendingPathComponent("applications")], desktops: ["Cacao"], delay: 0.3)
        var changes = 0
        let observation = catalog.observe { changes += 1 }
        for index in 0..<20 {
            try folder.write("app\(index).desktop", in: "applications", contents: Self.entry("App \(index)"))
        }
        for _ in 0..<60 where catalog.shown.count < 20 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(catalog.shown.count == 20)
        #expect(changes == 1)
        observation.cancel()
    }

    #endif
}

@Suite struct AppLauncherTests {

    let tool = DesktopEntry(id: "htop", name: "htop", exec: "htop %F", terminal: true)

    @Test func aTerminalAppRunsInTheFirstTerminal() {
        #expect(AppLauncher.commandLine(for: tool) { ["foot", "xterm"].contains($0) } == ["foot", "htop"])
        #expect(AppLauncher.commandLine(for: tool) { $0 == "gnome-terminal" } == ["gnome-terminal", "--", "htop"])
        #expect(AppLauncher.commandLine(for: tool) { ["x-terminal-emulator", "foot"].contains($0) } == ["x-terminal-emulator", "-e", "htop"])
        #expect(AppLauncher.commandLine(for: tool) { _ in false } == nil, "no terminal")
    }

    @Test func anActionRunsItsOwnCommand() {
        let steam = DesktopEntry(
            id: "steam", name: "Steam", exec: "steam %U",
            actions: [DesktopEntry.Action(id: "Store", name: "Store", exec: "steam steam://store")]
        )
        #expect(AppLauncher.commandLine(for: steam) { _ in true } == ["steam"])
        #expect(AppLauncher.commandLine(for: steam, action: steam.actions[0]) { _ in true } == ["steam", "steam://store"])
    }
}
