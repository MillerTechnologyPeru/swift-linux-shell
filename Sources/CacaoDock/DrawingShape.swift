//
//  DrawingShape.swift
//  CacaoDock
//

import CacaoDrawing
import CacaoSDL
import Foundation

/// One of the desktop's own drawings as a shape, in one color like a
/// symbol: scaled to fit and centered. The colors the drawing was made in
/// are not used.
struct DrawingShape: Shape {

    let drawing: VectorDrawing

    nonisolated func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / CGFloat(drawing.width), rect.height / CGFloat(drawing.height))
        let left = rect.midX - CGFloat(drawing.width) * scale / 2
        let top = rect.midY - CGFloat(drawing.height) * scale / 2
        func point(_ point: VectorDrawing.Point) -> CGPoint {
            CGPoint(x: left + CGFloat(point.x) * scale, y: top + CGFloat(point.y) * scale)
        }
        var path = Path()
        for shape in drawing.shapes {
            for element in shape.elements {
                switch element {
                case let .move(to):
                    path.move(to: point(to))
                case let .line(to):
                    path.addLine(to: point(to))
                case let .quadCurve(to, control):
                    path.addQuadCurve(to: point(to), control: point(control))
                case let .curve(to, control1, control2):
                    path.addCurve(to: point(to), control1: point(control1), control2: point(control2))
                case .closeSubpath:
                    path.closeSubpath()
                }
            }
        }
        return path
    }
}

extension VectorDrawing {

    /// The trash can. From Kenney's Game Icons (kenney.nl), released under
    /// Creative Commons Zero.
    static let trash = VectorDrawing(svg: """
        <svg width="50" height="50" viewBox="0 0 50 50" xmlns="http://www.w3.org/2000/svg">
          <path stroke="none" fill="#000000" d="M 30.05 12.1 L 35.05 12.1 Q 35.85 12.1 36.45 12.7 37.05 13.3 37.05 14.1 L 37.05 20 13.05 20 13.05 14.15 Q 13.05 13.3 13.6 12.7 14.2 12.1 15.05 12.1 L 20.05 12.1 20.05 11.15 Q 20.05 10.3 20.6 9.7 21.2 9.1 22.05 9.1 L 28.05 9.1 Q 28.85 9.1 29.45 9.7 30.05 10.3 30.05 11.1 L 30.05 12.1 M 35.05 44.1 L 15.05 44.1 Q 14.2 44.1 13.6 43.55 13.05 42.95 13.05 42.1 L 13.05 22 37.05 22 37.05 42.1 Q 37.05 42.95 36.45 43.55 35.85 44.1 35.05 44.1"/>
        </svg>
        """)!
}
