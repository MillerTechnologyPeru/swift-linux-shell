//
//  ScreenArrangements.swift
//  CacaoShellKit
//

import Foundation

/// Where a screen is among the others, and its scale.
public struct ScreenPlacement: Equatable, Codable, Sendable, CustomStringConvertible {

    /// The connector's name, such as `eDP-1` or `HDMI-A-1`, which stays
    /// the same from one session to the next.
    public var name: String

    /// The screen's top left corner among the screens, in points.
    public var x: Int

    public var y: Int

    public var scale: Double

    public init(name: String, x: Int, y: Int, scale: Double = 1) {
        self.name = name
        self.x = x
        self.y = y
        self.scale = scale
    }

    public var description: String {
        "\(name) at \(x),\(y)" + (scale == 1 ? "" : " ×\(scale)")
    }
}

/// How the screens were arranged, kept in
/// `$XDG_CONFIG_HOME/cacao/screens.json`.
///
/// An arrangement is kept for the screens it was made with, all of them:
/// a laptop with a monitor on its left at a desk and a projector above it
/// elsewhere has one for each. With other screens than any it was kept
/// for, the window server leaves them side by side.
public struct ScreenArrangements: Equatable, Codable, Sendable {

    /// The arrangements, each by its screens' names.
    public private(set) var arrangements: [String: [ScreenPlacement]]

    public init(arrangements: [String: [ScreenPlacement]] = [:]) {
        self.arrangements = arrangements
    }

    /// What an arrangement is kept under: its screens' names, whatever
    /// order they were found in.
    public static func key(for names: [String]) -> String {
        names.sorted().joined(separator: "\n")
    }

    /// The arrangement kept for exactly these screens, in their order.
    public func placements(for names: [String]) -> [ScreenPlacement]? {
        guard let kept = arrangements[Self.key(for: names)] else { return nil }
        let placements = names.compactMap { name in kept.first { $0.name == name } }
        return placements.count == names.count ? placements : nil
    }

    /// Keeps an arrangement for its screens, in place of any there was.
    public mutating func keep(_ placements: [ScreenPlacement]) {
        guard !placements.isEmpty else { return }
        arrangements[Self.key(for: placements.map(\.name))] = placements
    }
}

// MARK: - Storage

public extension ScreenArrangements {

    static func defaultFileURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let configHome = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        return URL(fileURLWithPath: configHome)
            .appendingPathComponent("cacao", isDirectory: true)
            .appendingPathComponent("screens.json")
    }

    /// The kept arrangements, or nil when none were kept or the file can't
    /// be read.
    static func load(from fileURL: URL = defaultFileURL()) -> ScreenArrangements? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(ScreenArrangements.self, from: data)
    }

    func save(to fileURL: URL = defaultFileURL()) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: fileURL, options: .atomic)
    }
}
