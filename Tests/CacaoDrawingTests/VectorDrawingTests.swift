//
//  VectorDrawingTests.swift
//  CacaoDrawingTests
//

import Testing
@testable import CacaoDrawing

private typealias Point = VectorDrawing.Point

@Test func readsPathsWithTheirFills() throws {
    let drawing = try #require(VectorDrawing(svg: """
        <svg width="32" height="24" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink">
          <defs/>
          <g>
            <path stroke="none" fill="#000000" d="M0 0 L32 0 32 24 0 24 0 0"/>
            <path id="d" stroke="none" fill="#FFF" d="M8 6 L24 6 Q26 12 24 18 L8 18"/>
            <path fill="none" d="M0 0 L1 1"/>
          </g>
        </svg>
        """))
    #expect(drawing.width == 32)
    #expect(drawing.height == 24)
    // The path with no fill isn't drawn.
    #expect(drawing.shapes.count == 2)
    #expect(drawing.shapes[0].fill == .black)
    #expect(drawing.shapes[1].fill == VectorDrawing.Color(red: 255, green: 255, blue: 255))
    #expect(drawing.shapes[1].elements == [
        .move(to: Point(x: 8, y: 6)),
        .line(to: Point(x: 24, y: 6)),
        .quadCurve(to: Point(x: 24, y: 18), control: Point(x: 26, y: 12)),
        .line(to: Point(x: 8, y: 18)),
    ])
}

@Test func sizeFromTheViewBox() throws {
    let drawing = try #require(VectorDrawing(svg: #"<svg viewBox="0 0 50 40"><path d="M0 0 L1 1"/></svg>"#))
    #expect(drawing.width == 50)
    #expect(drawing.height == 40)
    // A path with no fill named is black, as SVG has it.
    #expect(drawing.shapes.first?.fill == .black)
}

@Test func whatIsNotADrawing() {
    #expect(VectorDrawing(svg: "") == nil)
    #expect(VectorDrawing(svg: "<html></html>") == nil)
    // No size.
    #expect(VectorDrawing(svg: #"<svg><path d="M0 0 L1 1"/></svg>"#) == nil)
    // A fill that isn't one color.
    #expect(VectorDrawing(svg: #"<svg width="8" height="8"><path fill="url(#fade)" d="M0 0 L1 1"/></svg>"#) == nil)
    // Path data with an arc, which isn't read.
    #expect(VectorDrawing(svg: #"<svg width="8" height="8"><path d="M0 0 A4 4 0 0 1 8 8"/></svg>"#) == nil)
}

@Test func colors() {
    #expect(VectorDrawing.Color(hex: "#1A2b3C") == VectorDrawing.Color(red: 0x1A, green: 0x2B, blue: 0x3C))
    #expect(VectorDrawing.Color(hex: "#f08") == VectorDrawing.Color(red: 0xFF, green: 0x00, blue: 0x88))
    #expect(VectorDrawing.Color(hex: "red") == nil)
    #expect(VectorDrawing.Color(hex: "#12345") == nil)
    #expect(VectorDrawing.Color(hex: "#GGGGGG") == nil)
}

@Test func pathDataCommands() {
    // Absolute, with points after a move read as lines, and one command
    // letter for several curves.
    #expect(VectorDrawing.elements(pathData: "M1 2 3 4 Q5 6 7 8 9 10 11 12 Z") == [
        .move(to: Point(x: 1, y: 2)),
        .line(to: Point(x: 3, y: 4)),
        .quadCurve(to: Point(x: 7, y: 8), control: Point(x: 5, y: 6)),
        .quadCurve(to: Point(x: 11, y: 12), control: Point(x: 9, y: 10)),
        .closeSubpath,
    ])
    // Relative, with horizontal and vertical lines and a cubic curve.
    #expect(VectorDrawing.elements(pathData: "m10,10 h5 v-5 l1,1 c1,0 2,1 2,2 z m1 1") == [
        .move(to: Point(x: 10, y: 10)),
        .line(to: Point(x: 15, y: 10)),
        .line(to: Point(x: 15, y: 5)),
        .line(to: Point(x: 16, y: 6)),
        .curve(to: Point(x: 18, y: 8), control1: Point(x: 17, y: 6), control2: Point(x: 18, y: 7)),
        .closeSubpath,
        // After closing, the pen is back where the subpath started.
        .move(to: Point(x: 11, y: 11)),
    ])
    #expect(VectorDrawing.elements(pathData: "H5V6") == [
        .line(to: Point(x: 5, y: 0)),
        .line(to: Point(x: 5, y: 6)),
    ])
}

@Test func pathDataNumbers() {
    // Numbers run together: a sign or a second point starts the next one.
    #expect(VectorDrawing.elements(pathData: "M1.5-2.5L.5.25 1e1-2E-1") == [
        .move(to: Point(x: 1.5, y: -2.5)),
        .line(to: Point(x: 0.5, y: 0.25)),
        .line(to: Point(x: 10, y: -0.2)),
    ])
    #expect(VectorDrawing.elements(pathData: "") == [])
    // A point missing its second number.
    #expect(VectorDrawing.elements(pathData: "M1 2 L3") == nil)
    // Numbers before any command.
    #expect(VectorDrawing.elements(pathData: "1 2") == nil)
}
