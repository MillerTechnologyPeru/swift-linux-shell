//
//  ScreenArrangements.swift
//  CacaoShellKit
//

import Foundation

/// Where a screen is among the others, its scale, how it's turned, and what
/// it shows. What a file from before it was kept doesn't have is `nil`.
public struct ScreenPlacement: Equatable, Codable, Sendable, CustomStringConvertible {

    /// The connector's name, such as `eDP-1` or `HDMI-A-1`, which stays
    /// the same from one session to the next.
    public var name: String

    /// The screen's maker and model, or `nil` when it didn't say, or in a
    /// file from before it was kept.
    public var model: String?

    /// The screen's top left corner among the screens, in points.
    public var x: Int

    public var y: Int

    public var scale: Double

    /// Its Wayland output transform: see `ScreenRotation`. It's `nil` in a
    /// file from before it was kept.
    public var transform: Int?

    /// Its size in pixels and how often it shows a picture.
    public var mode: ScreenMode?

    public var isOn: Bool?

    /// Whether the menu bar and the dock are on it.
    public var isPrimary: Bool?

    /// The screen it shows the same as.
    public var mirrored: String?

    public var variableRefresh: Bool?

    public init(
        name: String,
        model: String? = nil,
        x: Int,
        y: Int,
        scale: Double = 1,
        transform: Int? = 0,
        mode: ScreenMode? = nil,
        isOn: Bool? = nil,
        isPrimary: Bool? = nil,
        mirrored: String? = nil,
        variableRefresh: Bool? = nil
    ) {
        self.name = name
        self.model = model.flatMap { $0.isEmpty ? nil : $0 }
        self.x = x
        self.y = y
        self.scale = scale
        self.transform = transform
        self.mode = mode
        self.isOn = isOn
        self.isPrimary = isPrimary
        self.mirrored = mirrored
        self.variableRefresh = variableRefresh
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        x = try container.decode(Int.self, forKey: .x)
        y = try container.decode(Int.self, forKey: .y)
        scale = try container.decode(Double.self, forKey: .scale)
        transform = try container.decodeIfPresent(Int.self, forKey: .transform).flatMap { (0 ..< 8).contains($0) ? $0 : nil }
        mode = try container.decodeIfPresent(ScreenMode.self, forKey: .mode)
        isOn = try container.decodeIfPresent(Bool.self, forKey: .isOn)
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary)
        mirrored = try container.decodeIfPresent(String.self, forKey: .mirrored)
        variableRefresh = try container.decodeIfPresent(Bool.self, forKey: .variableRefresh)
    }

    public var description: String {
        guard isOn != false else { return "\(name) off" }
        return (mirrored.map { "\(name) like \($0)" } ?? "\(name) at \(x),\(y)") + (mode.map { " \($0)" } ?? "") + (scale == 1 ? "" : " ×\(scale)") + (transform.map { $0 == 0 ? "" : " transform \($0)" } ?? "")
            + (isPrimary == true ? " primary" : "") + (variableRefresh == true ? " variable" : "")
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

    /// The arrangement kept for screens, unless one of them was another
    /// model on the same connector, whose scale wouldn't suit this one. A
    /// screen whose rotation or anything else wasn't kept stays as it is in
    /// that. It's none either if it would leave no screen on.
    public func placements(matching screens: [ScreenPlacement]) -> [ScreenPlacement]? {
        guard var kept = placements(for: screens.map(\.name)) else { return nil }
        for (index, screen) in screens.enumerated() {
            if let model = kept[index].model, let other = screen.model, model != other {
                return nil
            }
            kept[index].model = screen.model
            kept[index].transform = kept[index].transform ?? screen.transform
            kept[index].mode = kept[index].mode ?? screen.mode
            kept[index].isOn = kept[index].isOn ?? true
            kept[index].isPrimary = kept[index].isPrimary ?? (!kept.contains { $0.isPrimary == true } && index == 0)
            kept[index].variableRefresh = kept[index].variableRefresh ?? screen.variableRefresh
        }
        guard kept.contains(where: { $0.isOn == true && $0.mirrored == nil }) else { return nil }
        return kept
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

    /// The files an arrangement may be in, the user's first. The others are
    /// the system's, such as `/etc/xdg/cacao/screens.json`, for whoever
    /// hasn't arranged the screens: the login screen among them, which is a
    /// user of its own.
    static func fileURLs(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let directories = environment["XDG_CONFIG_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/etc/xdg"
        return [defaultFileURL(environment: environment)] + directories.split(separator: ":").map { directory in
            URL(fileURLWithPath: String(directory))
                .appendingPathComponent("cacao", isDirectory: true)
                .appendingPathComponent("screens.json")
        }
    }

    /// The arrangement kept for screens in the first file that has one.
    static func kept(for screens: [ScreenPlacement], in files: [URL] = fileURLs()) -> [ScreenPlacement]? {
        files.lazy.compactMap { load(from: $0)?.placements(matching: screens) }.first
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
