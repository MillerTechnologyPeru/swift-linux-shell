//
//  DesktopEntryTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct DesktopEntryTests {

    let contents = """
        [Desktop Entry]
        Type=Application
        Name=Text Editor
        Name[es]=Editor de texto
        Comment=Edit text files
        Icon=accessories-text-editor
        Exec="/usr/bin/text editor" --new-window %F
        StartupWMClass=org.example.TextEditor
        Categories=Utility;TextEditor;

        [Desktop Action new-window]
        Name=New Window
        Exec=text-editor --new-window
        """

    @Test func parsesMainGroup() throws {
        let entry = try #require(DesktopEntry(id: "org.example.TextEditor", contents: contents))
        #expect(entry.name == "Text Editor")
        #expect(entry.comment == "Edit text files")
        #expect(entry.icon == "accessories-text-editor")
        #expect(entry.categories == ["Utility", "TextEditor"])
        #expect(entry.noDisplay == false)
    }

    @Test func commandLineDropsFieldCodes() throws {
        let entry = try #require(DesktopEntry(id: "org.example.TextEditor", contents: contents))
        #expect(entry.commandLine == ["/usr/bin/text editor", "--new-window"])
    }

    @Test func matchesAppID() throws {
        let entry = try #require(DesktopEntry(id: "org.example.TextEditor", contents: contents))
        #expect(entry.matches(appID: "org.example.TextEditor"))
        #expect(entry.matches(appID: "TextEditor"))
        #expect(entry.matches(appID: "texteditor"))
        #expect(!entry.matches(appID: "editor"))
        #expect(!entry.matches(appID: ""))
        #expect(!entry.matches(appID: "org.example.Other"))
    }

    @Test func rejectsNonApplications() {
        #expect(DesktopEntry(id: "link", contents: "[Desktop Entry]\nType=Link\nName=Home\n") == nil)
    }

    @Test func earlierDirectoryWins() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let user = root.appendingPathComponent("user")
        let system = root.appendingPathComponent("system")
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: system.appendingPathComponent("vendor"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        try "[Desktop Entry]\nType=Application\nName=Mine\n".write(to: user.appendingPathComponent("app.desktop"), atomically: true, encoding: .utf8)
        try "[Desktop Entry]\nType=Application\nName=System\n".write(to: system.appendingPathComponent("app.desktop"), atomically: true, encoding: .utf8)
        try "[Desktop Entry]\nType=Application\nName=Nested\n".write(to: system.appendingPathComponent("vendor/tool.desktop"), atomically: true, encoding: .utf8)

        let entries = DesktopEntry.installed(in: [user, system])
        #expect(entries.map(\.id) == ["app", "vendor-tool"])
        #expect(entries.first?.name == "Mine")

        // One entry by its ID, as for an app whose entry came later.
        #expect(DesktopEntry.named("app", in: [user, system])?.name == "Mine")
        #expect(DesktopEntry.named("tool", in: [user, system]) == nil)
        #expect(DesktopEntry.named("../app", in: [user]) == nil)
    }

    // MARK: Languages, lists and actions

    let steam = """
        [Desktop Entry]
        Type=Application
        Name=Steam
        Name[es]=Steam (es)
        Name[es_PE]=Steam (Perú)
        Comment=Application for managing and playing games
        Comment[es]=Aplicación para juegos
        Keywords=Games;Store\\;Library;
        Keywords[es]=Juegos;Tienda;
        Exec=steam %U
        TryExec=/nonexistent/steam
        OnlyShowIn=Cacao;GNOME;
        NotShowIn=KDE;
        Actions=Store;Library;Missing;

        [Desktop Action Library]
        Name=Library
        Name[es]=Biblioteca
        Exec=steam steam://open/games

        [Desktop Action Store]
        Name=Store
        Exec=steam steam://store
        """

    @Test func languagesFromTheLocale() {
        #expect(DesktopEntry.languages(environment: ["LANG": "es_PE.UTF-8@euro"]) == ["es_PE@euro", "es_PE", "es@euro", "es"])
        #expect(DesktopEntry.languages(environment: ["LANG": "en_US.UTF-8", "LC_MESSAGES": "es_PE.UTF-8"]) == ["es_PE", "es"])
        #expect(DesktopEntry.languages(environment: ["LC_ALL": "de", "LANG": "es_PE"]) == ["de"])
        #expect(DesktopEntry.languages(environment: ["LANG": "C.UTF-8"]).isEmpty)
        #expect(DesktopEntry.languages(environment: [:]).isEmpty)
    }

    @Test func readsTheSessionsLanguage() throws {
        let peru = try #require(DesktopEntry(id: "steam", contents: steam, languages: ["es_PE", "es"]))
        #expect(peru.name == "Steam (Perú)")
        #expect(peru.untranslatedName == "Steam")
        #expect(peru.comment == "Aplicación para juegos")
        #expect(peru.keywords == ["Juegos", "Tienda"])
        #expect(peru.actions.map(\.name) == ["Store", "Biblioteca"])

        let english = try #require(DesktopEntry(id: "steam", contents: steam, languages: []))
        #expect(english.name == "Steam")
        // An escaped semicolon is part of a keyword.
        #expect(english.keywords == ["Games", "Store;Library"])
    }

    @Test func readsActionsInTheOrderListed() throws {
        let entry = try #require(DesktopEntry(id: "steam", contents: steam, languages: []))
        // Missing names no group, so it's left out.
        #expect(entry.actions.map(\.id) == ["Store", "Library"])
        #expect(entry.actions.first?.commandLine == ["steam", "steam://store"])
        #expect(entry.onlyShowIn == ["Cacao", "GNOME"])
        #expect(entry.notShowIn == ["KDE"])
        #expect(entry.tryExec == "/nonexistent/steam")
    }

    @Test func showsWhatTheEntrySays() throws {
        let entry = try #require(DesktopEntry(id: "steam", contents: steam, languages: []))
        let installed: (String) -> Bool = { _ in true }
        #expect(entry.isShown(desktops: ["Cacao"], isInstalled: installed))
        #expect(entry.isShown(desktops: ["gnome"], isInstalled: installed), "desktops ignore case")
        #expect(!entry.isShown(desktops: ["XFCE"], isInstalled: installed), "not in OnlyShowIn")
        #expect(!entry.isShown(desktops: ["GNOME", "KDE"], isInstalled: installed), "in NotShowIn")
        #expect(!entry.isShown(desktops: ["Cacao"]), "its TryExec isn't installed")

        var hidden = entry
        hidden.noDisplay = true
        #expect(!hidden.isShown(desktops: ["Cacao"], isInstalled: installed))
        #expect(DesktopEntry.currentDesktops(environment: [:]) == ["Cacao"])
        #expect(DesktopEntry.currentDesktops(environment: ["XDG_CURRENT_DESKTOP": "Cacao:GNOME"]) == ["Cacao", "GNOME"])
    }

    @Test func searchFindsEveryWord() throws {
        let peru = try #require(DesktopEntry(id: "steam", contents: steam, languages: ["es_PE", "es"]))
        #expect(peru.matches(search: ""))
        #expect(peru.matches(search: "stea"))
        #expect(peru.matches(search: "peru"), "accents are ignored")
        #expect(peru.matches(search: "tienda"), "a keyword")
        #expect(peru.matches(search: "juegos steam"))
        #expect(!peru.matches(search: "steam editor"))
        #expect(peru.matches(search: "STEAM"), "the untranslated name, in any case")
    }
}
