//
//  VectorRasterTests.swift
//  CacaoDrawingTests
//

import Testing
@testable import CacaoDrawing

private typealias Point = VectorDrawing.Point

private func square(_ fill: VectorDrawing.Color, from: Double, to: Double, clockwise: Bool = true) -> [VectorDrawing.Element] {
    let corners = [Point(x: from, y: from), Point(x: to, y: from), Point(x: to, y: to), Point(x: from, y: to)]
    let order = clockwise ? corners : [corners[0], corners[3], corners[2], corners[1]]
    return [.move(to: order[0]), .line(to: order[1]), .line(to: order[2]), .line(to: order[3]), .closeSubpath]
}

private let white = VectorDrawing.Color(red: 255, green: 255, blue: 255)

@Test func fillsWholePixels() {
    let drawing = VectorDrawing(width: 4, height: 4, shapes: [
        .init(fill: white, elements: square(white, from: 1, to: 3)),
    ])
    let pixels = drawing.rasterized(width: 4, height: 4)
    #expect(pixels.count == 16)
    for row in 0 ..< 4 {
        for column in 0 ..< 4 {
            let inside = (1 ... 2).contains(row) && (1 ... 2).contains(column)
            #expect(pixels[row * 4 + column] == (inside ? 0xFFFF_FFFF : 0), "row \(row), column \(column)")
        }
    }
}

@Test func scalesToTheSize() {
    let drawing = VectorDrawing(width: 4, height: 4, shapes: [
        .init(fill: .black, elements: square(.black, from: 1, to: 3)),
    ])
    let pixels = drawing.rasterized(width: 8, height: 8)
    #expect(pixels.count == 64)
    // Opaque black from 2 to 6, and nothing around it.
    #expect(pixels[2 * 8 + 2] == 0xFF00_0000)
    #expect(pixels[5 * 8 + 5] == 0xFF00_0000)
    #expect(pixels[1 * 8 + 2] == 0)
    #expect(pixels[6 * 8 + 5] == 0)
    #expect(drawing.rasterized(width: 0, height: 8).isEmpty)
}

@Test func edgesAreSmoothedAndPremultiplied() {
    // Half of each pixel in the second column, and all of the third.
    let drawing = VectorDrawing(width: 4, height: 1, shapes: [
        .init(fill: white, elements: [
            .move(to: Point(x: 1.5, y: 0)), .line(to: Point(x: 3, y: 0)),
            .line(to: Point(x: 3, y: 1)), .line(to: Point(x: 1.5, y: 1)),
        ]),
    ])
    let pixels = drawing.rasterized(width: 4, height: 1)
    #expect(pixels[0] == 0)
    // White at half coverage: each color is half, as the alpha is.
    #expect(pixels[1] == 0x8080_8080)
    #expect(pixels[2] == 0xFFFF_FFFF)
    #expect(pixels[3] == 0)
}

@Test func holesByTheNonzeroRule() {
    // A square with a smaller one inside, wound the other way: a hole.
    let ring = square(.black, from: 0, to: 6) + square(.black, from: 2, to: 4, clockwise: false)
    let holed = VectorDrawing(width: 6, height: 6, shapes: [.init(fill: .black, elements: ring)])
    #expect(holed.rasterized(width: 6, height: 6)[3 * 6 + 3] == 0)
    #expect(holed.rasterized(width: 6, height: 6)[1 * 6 + 1] == 0xFF00_0000)
    // Wound the same way, the inner square is filled too.
    let solid = square(.black, from: 0, to: 6) + square(.black, from: 2, to: 4)
    let filled = VectorDrawing(width: 6, height: 6, shapes: [.init(fill: .black, elements: solid)])
    #expect(filled.rasterized(width: 6, height: 6)[3 * 6 + 3] == 0xFF00_0000)
}

@Test func laterShapesCoverEarlierOnes() {
    let drawing = VectorDrawing(width: 4, height: 4, shapes: [
        .init(fill: .black, elements: square(.black, from: 0, to: 4)),
        .init(fill: white, elements: square(white, from: 1, to: 3)),
    ])
    let pixels = drawing.rasterized(width: 4, height: 4)
    #expect(pixels[0] == 0xFF00_0000)
    #expect(pixels[1 * 4 + 1] == 0xFFFF_FFFF)
}

@Test func curvesAreFilled() throws {
    // A circle of radius 8 from four quadratic curves covers about π·8².
    let drawing = try #require(VectorDrawing(svg: """
        <svg width="20" height="20"><path fill="#FFFFFF" d="M10 2 Q18 2 18 10 Q18 18 10 18 Q2 18 2 10 Q2 2 10 2 Z"/></svg>
        """))
    let pixels = drawing.rasterized(width: 20, height: 20)
    let covered = pixels.reduce(0.0) { $0 + Double($1 >> 24) / 255 }
    // Quadratic curves bulge a little past a true circle.
    #expect(covered > 200 && covered < 225)
    #expect(pixels[10 * 20 + 10] == 0xFFFF_FFFF)
    #expect(pixels[0] == 0)
}
