//
//  ArrangedScreen.swift
//  CacaoShellKit
//

/// A screen among the others.
public struct ArrangedScreen: Equatable, Sendable {

    /// The connector's name, such as `eDP-1` or `HDMI-A-1`.
    public var name: String

    /// The screen's maker and model, or empty when it doesn't say.
    public var model: String

    /// The screen's top left corner among the screens, in points.
    public var x: Int

    public var y: Int

    /// Its size in pixels, as it is before it's turned.
    public var pixelWidth: Int

    public var pixelHeight: Int

    /// Its size in millimeters, as it is before it's turned, or 0 when it
    /// doesn't say.
    public var physicalWidth: Int

    public var physicalHeight: Int

    /// Pixels to a point.
    public var scale: Double

    /// Its Wayland output transform.
    public var transform: Int

    public init(
        name: String,
        model: String = "",
        x: Int = 0,
        y: Int = 0,
        pixelWidth: Int,
        pixelHeight: Int,
        physicalWidth: Int = 0,
        physicalHeight: Int = 0,
        scale: Double = 1,
        transform: Int = 0
    ) {
        self.name = name
        self.model = model
        self.x = x
        self.y = y
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.physicalWidth = physicalWidth
        self.physicalHeight = physicalHeight
        self.scale = scale
        self.transform = transform
    }

    /// Its width as it's turned, in points.
    public var width: Int {
        points(rotation.swapsSides ? pixelHeight : pixelWidth)
    }

    /// Its height as it's turned, in points.
    public var height: Int {
        points(rotation.swapsSides ? pixelWidth : pixelHeight)
    }

    /// The whole points in some pixels, as the window server has them.
    private func points(_ pixels: Int) -> Int {
        scale > 0 ? Int(Float(pixels) / Float(scale)) : pixels
    }

    public var rotation: ScreenRotation {
        ScreenRotation(transform: transform)
    }

    /// The scales it can have.
    public var scaleChoices: [Double] {
        ScreenScale.choices(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    }

    /// The scale it has unless another is chosen.
    public var automaticScale: Double {
        ScreenScale.automatic(
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            physicalWidth: physicalWidth,
            physicalHeight: physicalHeight
        )
    }

    /// What's kept of it for the next time.
    public var placement: ScreenPlacement {
        ScreenPlacement(name: name, model: model, x: x, y: y, scale: scale, transform: transform)
    }
}

// MARK: - Changing one

public extension ArrangedScreen {

    /// What can be changed of a screen by itself.
    enum Change: Equatable, Sendable {
        case rotation(ScreenRotation)
        case scale(Double)
    }

    /// The screens with one changed, or `nil` when there's none by the name
    /// or it can't have the scale.
    ///
    /// The screen then has another width and height, so the ones to its
    /// right and the ones below it move by the difference, to stay beside
    /// it. Should that leave any over another, they're put side by side, in
    /// the order they were in from the left.
    static func changing(_ name: String, _ change: Change, in screens: [ArrangedScreen]) -> [ArrangedScreen]? {
        guard let index = screens.firstIndex(where: { $0.name == name }) else { return nil }
        let before = screens[index]
        var screens = screens
        switch change {
        case let .rotation(rotation):
            screens[index].transform = rotation.transform(replacing: before.transform)
        case let .scale(scale):
            guard let choice = ScreenScale.choice(scale, pixelWidth: before.pixelWidth, pixelHeight: before.pixelHeight) else { return nil }
            screens[index].scale = choice
        }
        let wider = screens[index].width - before.width
        let taller = screens[index].height - before.height
        guard wider != 0 || taller != 0 else { return screens }
        for other in screens.indices where other != index {
            if screens[other].x >= before.x + before.width {
                screens[other].x += wider
            }
            if screens[other].y >= before.y + before.height {
                screens[other].y += taller
            }
        }
        if anyOverlap(screens) {
            var x = 0
            for other in screens.indices.sorted(by: { (screens[$0].x, screens[$0].y) < (screens[$1].x, screens[$1].y) }) {
                screens[other].x = x
                screens[other].y = 0
                x += screens[other].width
            }
        }
        return screens
    }

    private static func anyOverlap(_ screens: [ArrangedScreen]) -> Bool {
        screens.indices.contains { first in
            screens[(first + 1)...].contains { $0.overlaps(screens[first]) }
        }
    }

    private func overlaps(_ other: ArrangedScreen) -> Bool {
        x < other.x + other.width && other.x < x + width && y < other.y + other.height && other.y < y + height
    }
}
