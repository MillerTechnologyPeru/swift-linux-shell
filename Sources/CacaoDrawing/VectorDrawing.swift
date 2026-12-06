//
//  VectorDrawing.swift
//  CacaoDrawing
//

import Foundation

/// A drawing made of filled paths, read from the part of SVG that drawing
/// tools export for flat artwork: `path` elements with a solid `fill` and
/// path data. That covers the desktop's own icons and cursors, so nothing
/// on the device needs an SVG library.
///
/// Strokes, gradients, transforms, groups' attributes and every other
/// element are not read.
public struct VectorDrawing: Equatable, Sendable {

    public struct Point: Equatable, Sendable {

        public var x: Double

        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public enum Element: Equatable, Sendable {
        case move(to: Point)
        case line(to: Point)
        case quadCurve(to: Point, control: Point)
        case curve(to: Point, control1: Point, control2: Point)
        case closeSubpath
    }

    public struct Color: Equatable, Sendable {

        public var red: UInt8

        public var green: UInt8

        public var blue: UInt8

        public init(red: UInt8, green: UInt8, blue: UInt8) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        public static let black = Color(red: 0, green: 0, blue: 0)

        /// A color written as `#RRGGBB` or `#RGB`.
        public init?(hex: String) {
            guard hex.hasPrefix("#") else { return nil }
            var digits = [UInt8]()
            for character in hex.dropFirst() {
                guard let digit = character.hexDigitValue else { return nil }
                digits.append(UInt8(digit))
            }
            switch digits.count {
            case 3:
                self.init(red: digits[0] * 17, green: digits[1] * 17, blue: digits[2] * 17)
            case 6:
                self.init(
                    red: digits[0] << 4 | digits[1],
                    green: digits[2] << 4 | digits[3],
                    blue: digits[4] << 4 | digits[5]
                )
            default:
                return nil
            }
        }
    }

    /// A path, filled with one color by the nonzero rule, as SVG fills.
    public struct Shape: Equatable, Sendable {

        public var fill: Color

        public var elements: [Element]

        public init(fill: Color, elements: [Element]) {
            self.fill = fill
            self.elements = elements
        }
    }

    /// The size the paths are drawn in.
    public var width: Double

    public var height: Double

    /// The shapes, from the back to the front.
    public var shapes: [Shape]

    public init(width: Double, height: Double, shapes: [Shape]) {
        self.width = width
        self.height = height
        self.shapes = shapes
    }

    /// Reads a drawing from SVG text.
    ///
    /// - Returns: `nil` when the text has no size, or a path can't be read.
    public init?(svg: String) {
        guard let root = Self.tags(named: "svg", in: svg).first else { return nil }
        var size: (width: Double, height: Double)?
        if let width = Self.attribute("width", of: root).flatMap(Double.init),
           let height = Self.attribute("height", of: root).flatMap(Double.init) {
            size = (width, height)
        } else if let viewBox = Self.attribute("viewBox", of: root) {
            let numbers = viewBox.split { $0 == " " || $0 == "," }.compactMap { Double($0) }
            if numbers.count == 4 {
                size = (numbers[2], numbers[3])
            }
        }
        guard let size, size.width > 0, size.height > 0 else { return nil }
        var shapes = [Shape]()
        for tag in Self.tags(named: "path", in: svg) {
            let fill = Self.attribute("fill", of: tag) ?? "#000000"
            guard fill != "none" else { continue }
            guard let color = Color(hex: fill),
                  let data = Self.attribute("d", of: tag),
                  let elements = Self.elements(pathData: data)
            else { return nil }
            shapes.append(Shape(fill: color, elements: elements))
        }
        self.init(width: size.width, height: size.height, shapes: shapes)
    }

    // MARK: Tags

    /// The opening tags with a name, each from its `<` to its `>`.
    static func tags(named name: String, in text: String) -> [Substring] {
        var tags = [Substring]()
        var rest = text[...]
        while let start = rest.range(of: "<" + name) {
            let after = rest[start.upperBound...]
            guard let end = after.firstIndex(of: ">") else { break }
            // `<path` and not `<pathology`.
            if let next = after.first, next == " " || next == "\n" || next == "\t" || next == "\r" || next == ">" || next == "/" {
                tags.append(rest[start.lowerBound ... end])
            }
            rest = rest[rest.index(after: end)...]
        }
        return tags
    }

    /// An attribute's value in an opening tag.
    static func attribute(_ name: String, of tag: Substring) -> String? {
        var rest = tag
        while let found = rest.range(of: name + "=\"") {
            // `d="…"` and not the end of `id="…"`.
            let before = rest[..<found.lowerBound].last
            let after = rest[found.upperBound...]
            if before == " " || before == "\n" || before == "\t" || before == "\r" {
                guard let end = after.firstIndex(of: "\"") else { return nil }
                return String(after[..<end])
            }
            rest = after
        }
        return nil
    }

    // MARK: Path data

    /// Reads SVG path data: the move, line, horizontal, vertical, quadratic,
    /// cubic and close commands, absolute and relative.
    ///
    /// - Returns: `nil` for another command, or numbers that don't fit one.
    public static func elements(pathData: String) -> [Element]? {
        var elements = [Element]()
        var scalars = pathData.unicodeScalars[...]
        var current = Point(x: 0, y: 0)
        var start = current
        var command: Unicode.Scalar?

        func skipSeparators() {
            while let first = scalars.first, first == " " || first == "," || first == "\n" || first == "\t" || first == "\r" {
                scalars.removeFirst()
            }
        }
        func number() -> Double? {
            skipSeparators()
            var text = ""
            var hasPoint = false
            var hasExponent = false
            while let scalar = scalars.first {
                switch scalar {
                case "0" ... "9":
                    break
                case "-", "+":
                    // A sign starts a number, or its exponent.
                    guard text.isEmpty || text.hasSuffix("e") || text.hasSuffix("E") else {
                        return Double(text)
                    }
                case ".":
                    // A second point starts the next number.
                    guard !hasPoint, !hasExponent else { return Double(text) }
                    hasPoint = true
                case "e", "E":
                    guard !hasExponent, !text.isEmpty else { return Double(text) }
                    hasExponent = true
                default:
                    return Double(text)
                }
                text.unicodeScalars.append(scalar)
                scalars.removeFirst()
            }
            return Double(text)
        }
        func point(relative: Bool) -> Point? {
            guard let x = number(), let y = number() else { return nil }
            return relative ? Point(x: current.x + x, y: current.y + y) : Point(x: x, y: y)
        }

        while true {
            skipSeparators()
            guard let next = scalars.first else { break }
            if next.properties.isAlphabetic {
                command = next
                scalars.removeFirst()
            } else if command == "M" {
                // More points after a move are lines.
                command = "L"
            } else if command == "m" {
                command = "l"
            }
            guard let command else { return nil }
            let relative = command.properties.isLowercase
            switch command {
            case "M", "m":
                guard let to = point(relative: relative) else { return nil }
                elements.append(.move(to: to))
                current = to
                start = to
            case "L", "l":
                guard let to = point(relative: relative) else { return nil }
                elements.append(.line(to: to))
                current = to
            case "H", "h":
                guard let x = number() else { return nil }
                current = Point(x: relative ? current.x + x : x, y: current.y)
                elements.append(.line(to: current))
            case "V", "v":
                guard let y = number() else { return nil }
                current = Point(x: current.x, y: relative ? current.y + y : y)
                elements.append(.line(to: current))
            case "Q", "q":
                guard let control = point(relative: relative), let to = point(relative: relative) else { return nil }
                elements.append(.quadCurve(to: to, control: control))
                current = to
            case "C", "c":
                guard let control1 = point(relative: relative),
                      let control2 = point(relative: relative),
                      let to = point(relative: relative)
                else { return nil }
                elements.append(.curve(to: to, control1: control1, control2: control2))
                current = to
            case "Z", "z":
                elements.append(.closeSubpath)
                current = start
            default:
                return nil
            }
        }
        return elements
    }
}
