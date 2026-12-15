//
//  DockBounce.swift
//  CacaoShellKit
//

/// An icon bouncing in the dock while its app starts. Times are in seconds,
/// on any one clock.
public struct DockBounce: Equatable, Sendable {

    /// How long an icon takes to its highest, and from there back down.
    static let rise = 0.30

    static let fall = 0.37

    /// One bounce.
    public static let period = rise + fall

    /// An app that still hasn't a window by then may never have one.
    public static let most = 12

    public let start: Double

    /// When it lands for the last time.
    public private(set) var end: Double

    public init(start: Double) {
        self.start = start
        end = start + Self.period * Double(Self.most)
    }

    /// The app has started: it stops when it next lands.
    public mutating func stop(at time: Double) {
        let bounces = ((time - start) / Self.period).rounded(.up)
        end = min(end, start + max(bounces, 1) * Self.period)
    }

    /// How high the icon is, from 0 where it rests to 1.
    public func height(at time: Double) -> Double {
        guard time > start, time < end else { return 0 }
        let phase = (time - start).truncatingRemainder(dividingBy: Self.period)
        // As something thrown: slowest at the top.
        let fromTop = phase < Self.rise ? 1 - phase / Self.rise : (phase - Self.rise) / Self.fall
        return 1 - fromTop * fromTop
    }
}
