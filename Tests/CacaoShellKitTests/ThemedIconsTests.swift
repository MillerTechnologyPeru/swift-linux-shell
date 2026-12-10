//
//  ThemedIconsTests.swift
//  CacaoShellKitTests
//
//  Icons read from icon themes written to a folder of the tests' own.
//

import Foundation
import Testing
@testable import CacaoShellKit

/// A PNG file's first bytes, which say its size, and nothing after them.
private func png(width: UInt8, height: UInt8) -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
          0, 0, 0, width, 0, 0, 0, height, 8, 6, 0, 0, 0])
}

private func write(_ data: Data, to path: String) throws {
    try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent,
        withIntermediateDirectories: true
    )
    try data.write(to: URL(fileURLWithPath: path))
}

private func index(_ name: String) -> Data {
    Data("""
    [Icon Theme]
    Name=\(name)
    Directories=24,24@2

    [24]
    Size=24
    Type=Fixed

    [24@2]
    Size=24
    Scale=2
    Type=Fixed
    """.utf8)
}

@Test func pngSizes() {
    let size = ThemedIcon.pixelSize(ofPNG: png(width: 48, height: 36))
    #expect(size?.width == 48)
    #expect(size?.height == 36)
    #expect(ThemedIcon.pixelSize(ofPNG: Data("not a picture, whatever its name".utf8)) == nil)
    #expect(ThemedIcon.pixelSize(ofPNG: Data()) == nil)
    #expect(ThemedIcon.pixelSize(ofPNG: png(width: 0, height: 36)) == nil)
}

@Test func themedIcons() throws {
    let root = NSTemporaryDirectory() + "cacao-themed-icons-" + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write(index("Hicolor"), to: root + "/hicolor/index.theme")
    try write(index("Ocean"), to: root + "/ocean/index.theme")
    try write(png(width: 24, height: 24), to: root + "/hicolor/24/editor.png")
    try write(png(width: 48, height: 48), to: root + "/hicolor/24@2/editor.png")
    try write(png(width: 24, height: 24), to: root + "/hicolor/24/notes.png")
    try write(png(width: 24, height: 24), to: root + "/hicolor/24/alarm-symbolic.png")
    try write(png(width: 96, height: 96), to: root + "/ocean/24@2/editor.png")
    try write(Data("broken".utf8), to: root + "/hicolor/24/broken.png")
    try write(png(width: 32, height: 32), to: root + "/app/tray.png")
    let icons = ThemedIcons(themeName: "hicolor", searchPaths: [root])
    #expect(icons.themeName == "hicolor")
    // The picture made for the screen, with its pixels to the point.
    #expect(icons.icon(named: "editor", size: 24, scale: 2)?.scale == 2)
    #expect(icons.icon(named: "editor", size: 24, scale: 1)?.scale == 1)
    // Or else the one there is, drawn at the size asked.
    #expect(icons.icon(named: "notes", size: 24, scale: 2)?.scale == 1)
    #expect(icons.icon(named: "editor", size: 12, scale: 2)?.scale == 2)
    #expect(icons.icon(named: "editor", size: 24)?.isSymbolic == false)
    #expect(icons.icon(named: "alarm-symbolic", size: 24)?.isSymbolic == true)
    // A file that isn't a picture, and names nothing has.
    #expect(icons.icon(named: "broken", size: 24) == nil)
    #expect(icons.icon(named: "nothing", size: 24) == nil)
    #expect(icons.icon(named: nil, size: 24) == nil)
    #expect(icons.icon(named: "", size: 24) == nil)
    #expect(icons.icon(named: "editor", size: 0) == nil)
    // An app's own folder goes first, and a path is read where it is.
    #expect(icons.icon(named: "tray", size: 16) == nil)
    #expect(icons.icon(named: "tray", size: 16, folder: root + "/app")?.scale == 2)
    #expect(icons.icon(named: root + "/app/tray.png", size: 32)?.scale == 1)
    // Another theme has its own pictures.
    #expect(icons.setThemeName("hicolor") == false)
    #expect(icons.setThemeName("") == false)
    #expect(icons.setThemeName("ocean") == true)
    #expect(icons.icon(named: "editor", size: 24, scale: 2)?.scale == 4)
    #expect(icons.icon(named: "notes", size: 24)?.scale == 1)
}

@Test func iconsDrawnFromSVG() throws {
    let root = NSTemporaryDirectory() + "cacao-themed-icons-" + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write(index("Hicolor"), to: root + "/hicolor/index.theme")
    let svg = Data("""
    <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#3584e4"/></svg>
    """.utf8)
    try write(svg, to: root + "/vector.svg")
    try write(svg, to: root + "/both.svg")
    try write(svg, to: root + "/shape-symbolic.svg")
    try write(png(width: 24, height: 24), to: root + "/hicolor/24/both.png")
    try write(Data("broken".utf8), to: root + "/broken.svg")
    let icons = ThemedIcons(themeName: "hicolor", searchPaths: [root])
    // A PNG the theme has is the picture, drawn or not.
    #expect(icons.icon(named: "both", size: 24, scale: 2)?.scale == 1)
    #expect(icons.icon(named: "broken", size: 24) == nil)
    // Where the system draws SVGs, one is drawn at the screen's size;
    // elsewhere the icon is missing, as before.
    guard let drawn = RenderedIcons.png(ofSVG: root + "/vector.svg", pixels: 48) else {
        #expect(icons.icon(named: "vector", size: 24, scale: 2) == nil)
        return
    }
    let size = ThemedIcon.pixelSize(ofPNG: drawn)
    #expect(size?.width == 48)
    #expect(size?.height == 48)
    #expect(icons.icon(named: "vector", size: 24, scale: 2)?.scale == 2)
    #expect(icons.icon(named: "vector", size: 24, scale: 2)?.isSymbolic == false)
    #expect(icons.icon(named: "shape-symbolic", size: 16, scale: 1)?.isSymbolic == true)
    #expect(RenderedIcons.png(ofSVG: root + "/nothing.svg", pixels: 48) == nil)
    #expect(RenderedIcons.png(ofSVG: root + "/vector.svg", pixels: 0) == nil)
}
