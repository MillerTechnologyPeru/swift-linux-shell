//
//  VectorRaster.swift
//  CacaoDrawing
//

extension VectorDrawing {

    /// How many rows of samples each pixel row gets. Along a row the
    /// coverage is exact.
    private static let samples = 8

    /// Draws the drawing at a size in pixels.
    ///
    /// - Returns: The rows from the top, each pixel as premultiplied ARGB,
    ///   which is what a cursor file holds.
    public func rasterized(width: Int, height: Int) -> [UInt32] {
        guard width > 0, height > 0 else { return [] }
        let scaleX = Double(width) / self.width
        let scaleY = Double(height) / self.height
        // Premultiplied, from 0 to 1.
        var red = [Double](repeating: 0, count: width * height)
        var green = red
        var blue = red
        var alpha = red
        for shape in shapes {
            let coverage = Self.coverage(of: shape.edges(scaleX: scaleX, scaleY: scaleY), width: width, height: height)
            let color = shape.fill
            for index in coverage.indices where coverage[index] > 0 {
                let source = min(coverage[index], 1)
                let rest = 1 - source
                red[index] = Double(color.red) / 255 * source + red[index] * rest
                green[index] = Double(color.green) / 255 * source + green[index] * rest
                blue[index] = Double(color.blue) / 255 * source + blue[index] * rest
                alpha[index] = source + alpha[index] * rest
            }
        }
        func byte(_ value: Double) -> UInt32 {
            UInt32((min(max(value, 0), 1) * 255).rounded())
        }
        return alpha.indices.map { index in
            byte(alpha[index]) << 24 | byte(red[index]) << 16 | byte(green[index]) << 8 | byte(blue[index])
        }
    }

    /// A straight piece of a shape's outline, in pixels.
    struct Edge {
        var x0: Double
        var y0: Double
        var x1: Double
        var y1: Double
    }

    /// How much of each pixel the outline covers, by the nonzero rule.
    private static func coverage(of edges: [Edge], width: Int, height: Int) -> [Double] {
        var coverage = [Double](repeating: 0, count: width * height)
        let weight = 1 / Double(samples)
        var crossings = [(x: Double, direction: Int)]()
        for row in 0 ..< height {
            for sample in 0 ..< samples {
                let y = Double(row) + (Double(sample) + 0.5) * weight
                crossings.removeAll(keepingCapacity: true)
                for edge in edges where (edge.y0 <= y) != (edge.y1 <= y) {
                    let x = edge.x0 + (y - edge.y0) * (edge.x1 - edge.x0) / (edge.y1 - edge.y0)
                    crossings.append((x, edge.y1 > edge.y0 ? 1 : -1))
                }
                crossings.sort { $0.x < $1.x }
                var winding = 0
                for index in crossings.indices.dropLast() {
                    winding += crossings[index].direction
                    guard winding != 0 else { continue }
                    let from = max(crossings[index].x, 0)
                    let to = min(crossings[index + 1].x, Double(width))
                    guard to > from else { continue }
                    for column in Int(from) ... min(Int(to), width - 1) {
                        let covered = min(to, Double(column + 1)) - max(from, Double(column))
                        if covered > 0 {
                            coverage[row * width + column] += covered * weight
                        }
                    }
                }
            }
        }
        return coverage
    }
}

extension VectorDrawing.Shape {

    /// How many lines stand in for a curve.
    private static let curveSegments = 16

    /// The outline as straight edges, scaled, with every subpath closed.
    func edges(scaleX: Double, scaleY: Double) -> [VectorDrawing.Edge] {
        var edges = [VectorDrawing.Edge]()
        var current = VectorDrawing.Point(x: 0, y: 0)
        var start = current
        func line(to end: VectorDrawing.Point) {
            edges.append(VectorDrawing.Edge(
                x0: current.x * scaleX, y0: current.y * scaleY,
                x1: end.x * scaleX, y1: end.y * scaleY
            ))
            current = end
        }
        for element in elements {
            switch element {
            case let .move(to):
                // An open subpath is filled as if it were closed.
                line(to: start)
                current = to
                start = to
            case let .line(to):
                line(to: to)
            case let .quadCurve(to, control):
                let from = current
                for step in 1 ... Self.curveSegments {
                    let t = Double(step) / Double(Self.curveSegments)
                    let u = 1 - t
                    line(to: VectorDrawing.Point(
                        x: u * u * from.x + 2 * u * t * control.x + t * t * to.x,
                        y: u * u * from.y + 2 * u * t * control.y + t * t * to.y
                    ))
                }
            case let .curve(to, control1, control2):
                let from = current
                for step in 1 ... Self.curveSegments {
                    let t = Double(step) / Double(Self.curveSegments)
                    let u = 1 - t
                    line(to: VectorDrawing.Point(
                        x: u * u * u * from.x + 3 * u * u * t * control1.x + 3 * u * t * t * control2.x + t * t * t * to.x,
                        y: u * u * u * from.y + 3 * u * u * t * control1.y + 3 * u * t * t * control2.y + t * t * t * to.y
                    ))
                }
            case .closeSubpath:
                line(to: start)
            }
        }
        line(to: start)
        return edges
    }
}
