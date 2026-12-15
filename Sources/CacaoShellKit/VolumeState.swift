//
//  VolumeState.swift
//  CacaoShellKit
//

/// The volume of the output sound plays from, as the menu bar shows it.
public struct VolumeState: Equatable, Hashable, Sendable {

    /// Whether there's a sound server with an output to play from.
    public var isAvailable: Bool

    /// From 0 to `limit`. An output turned up past that elsewhere reads as
    /// it.
    public var volume: Double

    /// How far the volume goes: 1 is full.
    public var limit: Double

    /// The limit where the settings let sound go past full.
    public static let louderLimit = 1.5

    public var isMuted: Bool

    public init(isAvailable: Bool = false, volume: Double = 0, isMuted: Bool = false, limit: Double = 1) {
        self.isAvailable = isAvailable
        self.limit = limit
        self.volume = min(max(volume, 0), limit)
        self.isMuted = isMuted
    }

    /// How much the volume keys change the volume by: sixteen presses from
    /// silence to full, as on a Mac.
    public static let step = 1.0 / 16

    /// The volume a press of a volume key goes to: the next step up or
    /// down, from wherever a slider left it.
    public func stepped(up: Bool) -> Double {
        let steps = volume / Self.step
        // Within a hair of a step counts as on it.
        let next = up ? (steps + 0.01).rounded(.down) + 1 : (steps - 0.01).rounded(.up) - 1
        return min(max(next * Self.step, 0), limit)
    }

    /// The symbol in the menu bar: a speaker with more waves the louder it
    /// is, or struck through when no sound comes out.
    public var symbolName: String {
        if isMuted || volume <= 0 {
            return "speaker.slash"
        }
        if volume < 1.0 / 3 {
            return "speaker.wave.1"
        }
        if volume < 2.0 / 3 {
            return "speaker.wave.2"
        }
        return "speaker.wave.3"
    }

    /// The volume as a percentage, for the menu.
    public var percent: Int {
        Int((volume * 100).rounded())
    }

    /// What the menu says: the volume, or that it's muted.
    public var title: String {
        isMuted ? "Muted" : "Volume \(percent)%"
    }
}
