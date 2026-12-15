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

    /// The transform that has it the right way up, for a panel mounted
    /// sideways or upside down in its case.
    public var panelTransform: Int

    /// How often it shows a picture, in thousandths of a hertz, or 0 when
    /// it doesn't say.
    public var refresh: Int

    /// What else it can show, or empty when it doesn't say.
    public var modes: [ScreenMode]

    /// Whether it's turned on. One that's off isn't among the others.
    public var isOn: Bool

    /// Whether the menu bar, the dock and new notifications are on it.
    public var isPrimary: Bool

    /// The screen it shows the same as, in place of being one of its own.
    public var mirrored: String?

    /// Whether it can wait for an app's next picture, and does: its refresh
    /// rate then varies.
    public var variableRefresh: VariableRefresh

    /// Whether its colors can be warmed, for Night Light.
    public var canBeTinted: Bool

    public enum VariableRefresh: UInt32, Equatable, Sendable {
        case unavailable = 0
        case off = 1
        case on = 2
    }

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
        transform: Int = 0,
        panelTransform: Int = 0,
        refresh: Int = 0,
        modes: [ScreenMode] = [],
        isOn: Bool = true,
        isPrimary: Bool = false,
        mirrored: String? = nil,
        variableRefresh: VariableRefresh = .unavailable,
        canBeTinted: Bool = false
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
        self.panelTransform = panelTransform
        self.refresh = refresh
        self.modes = modes
        self.isOn = isOn
        self.isPrimary = isPrimary
        self.mirrored = mirrored
        self.variableRefresh = variableRefresh
        self.canBeTinted = canBeTinted
    }

    /// Its width as it's turned, in points.
    public var width: Int {
        points(isOnItsSide ? pixelHeight : pixelWidth)
    }

    /// Its height as it's turned, in points.
    public var height: Int {
        points(isOnItsSide ? pixelWidth : pixelHeight)
    }

    /// Whether its transform swaps its width and height.
    private var isOnItsSide: Bool {
        !transform.isMultiple(of: 2)
    }

    /// The whole points in some pixels, as the window server has them.
    private func points(_ pixels: Int) -> Int {
        scale > 0 ? Int(Float(pixels) / Float(scale)) : pixels
    }

    /// How far it's turned from the right way up.
    public var rotation: ScreenRotation {
        ScreenRotation(transform: transform, panel: panelTransform)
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

    /// Whether it's the computer's own, by the kind of connector it's on.
    public var isBuiltIn: Bool {
        ["eDP-", "LVDS-", "DSI-"].contains { name.hasPrefix($0) }
    }

    /// Whether it's one of the screens windows are on: on, and not showing
    /// the same as another.
    public var isShown: Bool {
        isOn && mirrored == nil
    }

    /// What's kept of it for the next time.
    public var placement: ScreenPlacement {
        ScreenPlacement(
            name: name, model: model, x: x, y: y, scale: scale, transform: transform,
            mode: ScreenMode(width: pixelWidth, height: pixelHeight, refresh: refresh),
            isOn: isOn, isPrimary: isPrimary, mirrored: mirrored, variableRefresh: variableRefresh == .on
        )
    }
}

// MARK: - Changing one

public extension ArrangedScreen {

    /// What can be changed of a screen by itself.
    enum Change: Equatable, Sendable {
        case rotation(ScreenRotation)
        case scale(Double)
        case mode(ScreenMode)
        /// Whether it's turned on.
        case on(Bool)
        /// It has the menu bar and the dock.
        case primary
        /// It shows the same as another, or with `nil` is one of its own.
        case mirrored(String?)
        case variableRefresh(Bool)
    }

    /// The screens with one changed, or `nil` when there's none by the name
    /// or it can't be so.
    ///
    /// A screen that then has another width and height moves the ones to
    /// its right and the ones below it by the difference, so they stay
    /// beside it. Should that leave any over another, they're put side by
    /// side, in the order they were in from the left. So are those that
    /// are left with a gap between them, when one is turned off.
    static func changing(_ name: String, _ change: Change, in screens: [ArrangedScreen]) -> [ArrangedScreen]? {
        guard let index = screens.firstIndex(where: { $0.name == name }) else { return nil }
        let before = screens[index]
        var screens = screens
        switch change {
        case let .rotation(rotation):
            screens[index].transform = rotation.transform(replacing: before.transform, panel: before.panelTransform)
        case let .scale(scale):
            // One that shows the same as another has the scale that fits.
            guard before.mirrored == nil,
                  let choice = ScreenScale.choice(scale, pixelWidth: before.pixelWidth, pixelHeight: before.pixelHeight)
            else { return nil }
            screens[index].scale = choice
        case let .mode(mode):
            // The nearest rate it has at the size, which is the rate when
            // it's one of its own.
            guard let offered = before.modes.filter({ $0.width == mode.width && $0.height == mode.height })
                .min(by: { abs($0.refresh - mode.refresh) < abs($1.refresh - mode.refresh) })
            else { return nil }
            screens[index].show(offered)
        case let .on(isOn):
            guard isOn != before.isOn else { return screens }
            screens[index].isOn = isOn
            screens[index].mirrored = nil
            if isOn {
                screens[index].scale = screens[index].nearestScale
                putLast(index, in: &screens)
            } else {
                leave(index, in: &screens)
            }
        case .primary:
            guard before.isShown else { return nil }
            for other in screens.indices {
                screens[other].isPrimary = other == index
            }
        case let .mirrored(source?):
            guard source != name, before.isOn, screens.contains(where: { $0.name == source && $0.isShown }) else { return nil }
            screens[index].mirrored = source
            leave(index, in: &screens)
        case .mirrored(nil):
            guard before.mirrored != nil else { return screens }
            screens[index].mirrored = nil
            if let preferred = before.modes.first(where: \.isPreferred) {
                screens[index].show(preferred)
            }
            screens[index].scale = screens[index].automaticScale
            putLast(index, in: &screens)
        case let .variableRefresh(isOn):
            guard before.variableRefresh != .unavailable else { return nil }
            screens[index].variableRefresh = isOn ? .on : .off
        }
        guard screens.contains(where: \.isShown) else { return nil }
        settle(&screens, around: screens[index].isShown && before.isShown ? (index, before) : nil)
        return screens
    }

    /// The screens with their top left corners at other points, or `nil`
    /// when one isn't there, they'd be over one another, or there'd be a
    /// gap the pointer can't cross.
    static func moving(_ points: [String: (x: Int, y: Int)], in screens: [ArrangedScreen]) -> [ArrangedScreen]? {
        var moved = screens
        for (name, point) in points {
            guard let index = moved.firstIndex(where: { $0.name == name && $0.isShown }) else { return nil }
            moved[index].x = point.x
            moved[index].y = point.y
        }
        guard !anyOverlap(moved), areTogether(moved) else { return nil }
        settle(&moved, around: nil)
        return moved
    }

    /// Screens nothing was kept for, when some are off or show the same as
    /// others, as they were with a screen that has gone: each on and one of
    /// its own, side by side.
    static func sideBySide(_ screens: [ArrangedScreen]) -> [ArrangedScreen] {
        var screens = screens
        for index in screens.indices where !screens[index].isShown {
            if screens[index].mirrored != nil {
                screens[index].scale = screens[index].automaticScale
            }
            screens[index].isOn = true
            screens[index].mirrored = nil
            putLast(index, in: &screens)
        }
        settle(&screens, around: nil)
        return screens
    }

    /// Has the mode, with the scale it had if the mode can, or the one
    /// nearest it.
    private mutating func show(_ mode: ScreenMode) {
        pixelWidth = mode.width
        pixelHeight = mode.height
        refresh = mode.refresh
        scale = nearestScale
    }

    private var nearestScale: Double {
        scaleChoices.min { abs($0 - scale) < abs($1 - scale) } ?? 1
    }

    /// Puts a screen to the right of the others, level with the rightmost.
    private static func putLast(_ index: Int, in screens: inout [ArrangedScreen]) {
        let others = screens.indices.filter { $0 != index && screens[$0].isShown }
        let last = others.max { screens[$0].x + screens[$0].width < screens[$1].x + screens[$1].width }
        screens[index].x = last.map { screens[$0].x + screens[$0].width } ?? 0
        screens[index].y = last.map { screens[$0].y } ?? 0
    }

    /// A screen is no longer one of its own: the ones that showed the same
    /// as it show the same as another, or are their own with none left, and
    /// another is primary if it was.
    private static func leave(_ index: Int, in screens: inout [ArrangedScreen]) {
        var shown = screens.indices.filter { screens[$0].isShown }
        let mirroring = screens.indices.filter { screens[$0].mirrored == screens[index].name }
        if shown.isEmpty, let first = mirroring.first {
            screens[first].mirrored = nil
            screens[first].scale = screens[first].automaticScale
            shown = [first]
        }
        if screens[index].isPrimary, let next = shown.first(where: { screens[$0].isBuiltIn }) ?? shown.first {
            screens[next].isPrimary = true
        }
        screens[index].isPrimary = false
        let primary = screens.first { $0.isShown && $0.isPrimary } ?? screens.first(where: \.isShown)
        for other in mirroring where screens[other].mirrored != nil {
            screens[other].mirrored = primary?.name
        }
    }

    /// Puts the screens beside one another again after one has changed, with
    /// the first corner at 0,0, and fits those that show the same as
    /// another to it.
    private static func settle(_ screens: inout [ArrangedScreen], around changed: (index: Int, before: ArrangedScreen)?) {
        if let (index, before) = changed {
            let wider = screens[index].width - before.width
            let taller = screens[index].height - before.height
            for other in screens.indices where other != index {
                if screens[other].x >= before.x + before.width {
                    screens[other].x += wider
                }
                if screens[other].y >= before.y + before.height {
                    screens[other].y += taller
                }
            }
        }
        if anyOverlap(screens) || !areTogether(screens) {
            var x = 0
            for other in screens.indices.filter({ screens[$0].isShown })
                .sorted(by: { (screens[$0].x, screens[$0].y) < (screens[$1].x, screens[$1].y) }) {
                screens[other].x = x
                screens[other].y = 0
                x += screens[other].width
            }
        }
        let shown = screens.filter(\.isShown)
        let left = shown.map(\.x).min() ?? 0
        let top = shown.map(\.y).min() ?? 0
        for index in screens.indices where screens[index].isShown {
            screens[index].x -= left
            screens[index].y -= top
        }
        for index in screens.indices {
            guard let source = screens[index].mirrored.flatMap({ name in screens.first { $0.name == name } }) else { continue }
            screens[index].fit(source)
        }
    }

    /// Shows all of another screen: in the same mode if it has it, and
    /// otherwise the one it prefers, with the scale that leaves the least
    /// around the edges.
    private mutating func fit(_ source: ArrangedScreen) {
        let same = modes.filter { $0.width == source.pixelWidth && $0.height == source.pixelHeight }
        if let mode = same.max(by: { $0.refresh < $1.refresh }) ?? modes.first(where: \.isPreferred) {
            pixelWidth = mode.width
            pixelHeight = mode.height
            refresh = mode.refresh
        }
        x = source.x
        y = source.y
        let (across, down) = isOnItsSide ? (pixelHeight, pixelWidth) : (pixelWidth, pixelHeight)
        guard source.width > 0, source.height > 0 else { return }
        scale = min(Double(across) / Double(source.width), Double(down) / Double(source.height))
    }

    private static func anyOverlap(_ screens: [ArrangedScreen]) -> Bool {
        let shown = screens.filter(\.isShown)
        return shown.indices.contains { first in
            shown[(first + 1)...].contains { $0.overlaps(shown[first]) }
        }
    }

    private func overlaps(_ other: ArrangedScreen) -> Bool {
        x < other.x + other.width && other.x < x + width && y < other.y + other.height && other.y < y + height
    }

    /// Whether the pointer can get from each screen to every other.
    private static func areTogether(_ screens: [ArrangedScreen]) -> Bool {
        var apart = screens.filter(\.isShown)
        guard let first = apart.popLast() else { return true }
        var reached = [first]
        while let screen = reached.popLast() {
            reached += apart.filter { $0.touches(screen) }
            apart.removeAll { $0.touches(screen) }
        }
        return apart.isEmpty
    }

    /// Whether they share some of an edge, more than a corner.
    private func touches(_ other: ArrangedScreen) -> Bool {
        let across = min(x + width, other.x + other.width) - max(x, other.x)
        let down = min(y + height, other.y + other.height) - max(y, other.y)
        return (across == 0 && down > 0) || (down == 0 && across > 0)
    }
}
