//
//  FlatpakAppTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct FlatpakAppTests {

    @Test func readsTheAppsName() {
        let info = """
            [Application]
            name=org.luanti.luanti
            runtime=runtime/org.freedesktop.Platform/x86_64/26.08

            [Instance]
            name=something-else
            """
        #expect(FlatpakApp.id(inInfo: info) == "org.luanti.luanti")
        #expect(FlatpakApp.id(inInfo: "[Runtime]\nname=org.gnome.Platform\n") == nil)
        #expect(FlatpakApp.id(inInfo: "[Application]\nname=../../etc/passwd\n") == nil)
        #expect(FlatpakApp.id(inInfo: "") == nil)
    }

    @Test func aProcessOutsideFlatpakHasNone() {
        #expect(FlatpakApp.id(ofProcess: ProcessInfo.processInfo.processIdentifier) == nil)
        #expect(FlatpakApp.id(ofProcess: 0) == nil)
    }

    @Test func onlyRegularFilesAreRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("file")
        try "[Application]\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(FlatpakApp.info(atPath: file.path) == "[Application]\n")
        // Opening a pipe with no writer would otherwise wait for one.
        let pipe = folder.appendingPathComponent("pipe")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(FlatpakApp.info(atPath: pipe.path) == nil)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(FlatpakApp.info(atPath: link.path) == nil)
    }

    @Test func findsTheEntryOfAWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func add(_ id: String, _ keys: String) throws {
            try "[Desktop Entry]\nType=Application\n\(keys)\n"
                .write(to: folder.appendingPathComponent(id + ".desktop"), atomically: true, encoding: .utf8)
        }
        try add("org.luanti.luanti", "Name=Luanti\nStartupWMClass=luanti")
        try add("org.neverball.Neverball", "Name=Neverball")
        try add("org.neverball.Neverball.Neverputt", "Name=Neverputt")
        try add("org.libreoffice.LibreOffice", "Name=LibreOffice\nStartupWMClass=libreoffice-startcenter")
        try add("org.libreoffice.LibreOffice.writer", "Name=Writer\nStartupWMClass=libreoffice-writer")

        func entry(_ flatpak: String, _ appID: String) -> String? {
            FlatpakApp.desktopID(ofFlatpak: flatpak, appID: appID, in: [folder])
        }
        // Named after the program inside, which no entry mentions.
        #expect(entry("org.luanti.luanti", "luanti.bin") == "org.luanti.luanti")
        // One Flatpak, two apps.
        #expect(entry("org.neverball.Neverball", "neverball") == "org.neverball.Neverball")
        #expect(entry("org.neverball.Neverball", "neverputt") == "org.neverball.Neverball.Neverputt")
        #expect(entry("org.libreoffice.LibreOffice", "libreoffice-writer") == "org.libreoffice.LibreOffice.writer")
        // Another app whose ID only starts the same isn't one of its own.
        #expect(entry("org.neverball.Never", "neverball") == nil)
        #expect(entry("org.example.Missing", "missing") == nil)
    }
}
