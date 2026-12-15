//
//  ScreenRotation.swift
//  CacaoShellKit
//

/// How far a screen's picture is turned, clockwise, for a screen that
/// stands on its side or upside down.
public enum ScreenRotation: UInt32, CaseIterable, Codable, Sendable {

    case none = 0

    case clockwise = 90

    case half = 180

    case counterclockwise = 270

    /// The rotation in one of Wayland's output transforms, which turn the
    /// picture counterclockwise, from 0 to 3, and the mirrored ones of
    /// those, from 4 to 7. `panel` is the transform that has the screen
    /// the right way up, which is no rotation: a panel mounted sideways in
    /// its case has one other than 0.
    public init(transform: Int, panel: Int = 0) {
        switch (transform - panel) & 3 {
        case 1: self = .counterclockwise
        case 2: self = .half
        case 3: self = .clockwise
        default: self = .none
        }
    }

    /// The Wayland output transform with this rotation, mirrored if the
    /// one it replaces is.
    public func transform(replacing transform: Int = 0, panel: Int = 0) -> Int {
        let turns = switch self {
        case .none: 0
        case .counterclockwise: 1
        case .half: 2
        case .clockwise: 3
        }
        return (transform & 4) | (turns + panel) & 3
    }
}
