//
//  ScreenMode.swift
//  CacaoShellKit
//

/// A size and refresh rate a screen can show.
public struct ScreenMode: Equatable, Hashable, Codable, Sendable, CustomStringConvertible {

    /// Its size in pixels, as the screen is before it's turned.
    public var width: Int

    public var height: Int

    /// Pictures in a thousand seconds, such as 59,951, or 0 when the
    /// screen doesn't say.
    public var refresh: Int

    /// Whether it's the one the screen says suits it.
    public var isPreferred: Bool

    public init(width: Int, height: Int, refresh: Int = 0, isPreferred: Bool = false) {
        self.width = width
        self.height = height
        self.refresh = refresh
        self.isPreferred = isPreferred
    }

    public var description: String {
        "\(width)×\(height)" + (refresh > 0 ? " at \((Double(refresh) / 10).rounded() / 100) Hz" : "")
    }

    /// Whether it's the same size and rate, preferred or not.
    public func isSame(as other: ScreenMode) -> Bool {
        width == other.width && height == other.height && refresh == other.refresh
    }
}
