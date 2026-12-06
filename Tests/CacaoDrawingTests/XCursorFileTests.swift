//
//  XCursorFileTests.swift
//  CacaoDrawingTests
//

import Testing
@testable import CacaoDrawing

@Test func writesTheFormat() {
    let file = XCursorFile(images: [
        .init(nominalSize: 24, width: 2, height: 1, xHotspot: 1, yHotspot: 0, pixels: [0xFF00_0000, 0x8040_2010]),
    ])
    let data = file.data
    func number(_ index: Int) -> UInt32 {
        let offset = index * 4
        return UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }
    #expect(Array(data[0 ..< 4]) == Array("Xcur".utf8))
    // The file header: its size, the version, and one image.
    #expect(number(1) == 16)
    #expect(number(2) == 0x0001_0000)
    #expect(number(3) == 1)
    // The table of contents: an image, for size 24, after the table.
    #expect(number(4) == 0xFFFD_0002)
    #expect(number(5) == 24)
    #expect(number(6) == 28)
    // The image: its header, then the pixels.
    #expect(number(7) == 36)
    #expect(number(8) == 0xFFFD_0002)
    #expect(number(9) == 24)
    #expect(number(10) == 1)
    #expect(number(11) == 2)
    #expect(number(12) == 1)
    #expect(number(13) == 1)
    #expect(number(14) == 0)
    #expect(number(15) == 0)
    #expect(number(16) == 0xFF00_0000)
    #expect(number(17) == 0x8040_2010)
    #expect(data.count == 18 * 4)
    // Least significant byte first.
    #expect(Array(data[17 * 4 ..< 18 * 4]) == [0x10, 0x20, 0x40, 0x80])
}

@Test func readsBackWhatItWrote() throws {
    let file = XCursorFile(images: [
        .init(nominalSize: 24, width: 3, height: 2, xHotspot: 1, yHotspot: 1, pixels: [1, 2, 3, 4, 5, 6]),
        .init(nominalSize: 48, width: 1, height: 1, xHotspot: 0, yHotspot: 0, pixels: [0xFFFF_FFFF]),
    ])
    #expect(XCursorFile(data: file.data) == file)
    #expect(XCursorFile(images: []).data.count == 16)
    #expect(XCursorFile(data: XCursorFile(images: []).data)?.images.isEmpty == true)
}

@Test func whatIsNotACursorFile() {
    #expect(XCursorFile(data: []) == nil)
    #expect(XCursorFile(data: Array("not a cursor at all".utf8)) == nil)
    // Cut short in the pixels.
    let whole = XCursorFile(images: [
        .init(nominalSize: 24, width: 2, height: 2, xHotspot: 0, yHotspot: 0, pixels: [1, 2, 3, 4]),
    ]).data
    #expect(XCursorFile(data: Array(whole.dropLast(3))) == nil)
}
