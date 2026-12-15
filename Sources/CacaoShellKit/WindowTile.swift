//
//  WindowTile.swift
//  CacaoShellKit
//

/// A part of the screen a window fills: what it's dropped at an edge for.
public enum WindowTile: Equatable, Sendable {

    case left
    case right
    /// All of it, as a maximized window does.
    case whole

    /// A place among the screens.
    public struct Area: Equatable, Sendable {

        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// How near an edge the pointer is at it.
    public static let reach = 4.0

    /// What a window dragged to a point of a screen is dropped into, or
    /// `nil` for where it is.
    public init?(x: Double, y: Double, in screen: Area) {
        if y < Double(screen.y) + Self.reach {
            self = .whole
        } else if x < Double(screen.x) + Self.reach {
            self = .left
        } else if x >= Double(screen.x + screen.width) - Self.reach {
            self = .right
        } else {
            return nil
        }
    }

    /// What it fills of the area windows have.
    public func frame(in area: Area) -> Area {
        let half = area.width / 2
        switch self {
        case .left:
            return Area(x: area.x, y: area.y, width: half, height: area.height)
        case .right:
            return Area(x: area.x + half, y: area.y, width: area.width - half, height: area.height)
        case .whole:
            return area
        }
    }

    /// Where a window that filled a part goes as it's dragged away with its
    /// own size back: its title bar under the pointer, as far along as the
    /// pointer was.
    public static func detached(_ size: (width: Int, height: Int), from filled: Area, x: Double, y: Double) -> Area {
        let along = filled.width > 0 ? min(max((x - Double(filled.x)) / Double(filled.width), 0), 1) : 0.5
        let down = min(max(y - Double(filled.y), 0), Double(size.height))
        return Area(
            x: Int((x - along * Double(size.width)).rounded()),
            y: Int((y - down).rounded()),
            width: size.width,
            height: size.height
        )
    }
}

/// How many spaces there are.
public struct SpaceRules: Equatable, Sendable {

    /// As many as there can be.
    public static let most = 36

    /// A fixed number, or `nil` for as many as are used and one more.
    public var fixedCount: Int?

    public init(fixedCount: Int? = 4) {
        self.fixedCount = fixedCount
    }

    public init(_ options: DesktopOptions) {
        fixedCount = options[.spacesAreDynamic] ? nil : min(max(Int(options[.spaceCount]), 1), Self.most)
    }

    /// - Parameters:
    ///   - used: The spaces with windows.
    ///   - current: The one shown.
    public func count(used: some Sequence<Int>, current: Int) -> Int {
        if let fixedCount { return fixedCount }
        // The last is empty: past those with windows, or the one shown.
        let last = used.max().map { $0 + 1 } ?? 0
        return min(max(last, current) + 1, Self.most)
    }
}
