//
//  DockLaunchers.swift
//  CacaoShellKit
//

import Foundation

/// The apps kept in the dock: their desktop file IDs, in the dock's order,
/// kept in `$XDG_CONFIG_HOME/cacao/dock.json`.
///
/// Until the user keeps or removes an app there's no file, and the dock
/// shows `defaults(among:)`.
public struct DockLaunchers: Equatable, Codable, Sendable {

    /// Desktop file IDs, in the dock's order.
    public private(set) var ids: [String]

    public init(ids: [String] = []) {
        var seen = Set<String>()
        self.ids = ids.filter { seen.insert($0).inserted }
    }

    public func contains(_ id: String) -> Bool {
        ids.contains(id)
    }

    /// Keeps an app in the dock, after the others. Does nothing if it's
    /// already there.
    public mutating func add(_ id: String) {
        guard !contains(id) else { return }
        ids.append(id)
    }

    public mutating func remove(_ id: String) {
        ids.removeAll { $0 == id }
    }

    /// Moves an app to the place another has, which makes room by moving
    /// toward where the app was. Does nothing unless both are kept.
    public mutating func move(_ id: String, toPlaceOf other: String) {
        guard id != other,
              let from = ids.firstIndex(of: id),
              let to = ids.firstIndex(of: other)
        else { return }
        ids.remove(at: from)
        ids.insert(id, at: to)
    }

    /// The launchers' desktop entries, in the dock's order. Apps that are
    /// no longer installed are skipped, and stay in the list in case they
    /// come back.
    public func entries(among installed: [DesktopEntry]) -> [DesktopEntry] {
        ids.compactMap { id in
            installed.first { $0.id == id }
        }
    }
}

// MARK: - Defaults

public extension DockLaunchers {

    /// The apps a dock nobody has changed has, in its order: Files,
    /// Software and Settings. Every other app is in the app grid.
    static let defaultIDs = [
        "org.pureswift.files",
        "org.pureswift.software",
        "org.pureswift.settings",
    ]

    /// The launchers of a dock nobody has changed: those of `defaultIDs`
    /// that are installed, can be launched and aren't hidden.
    static func defaults(among installed: [DesktopEntry]) -> DockLaunchers {
        DockLaunchers(
            ids: defaultIDs.filter { id in
                installed.contains { $0.id == id && !$0.noDisplay && $0.commandLine != nil }
            }
        )
    }

    /// The launchers of a dock nobody has changed: the first apps that can
    /// be launched and aren't hidden, in the order given.
    static func defaults(among installed: [DesktopEntry], limit: Int) -> DockLaunchers {
        DockLaunchers(
            ids: installed
                .filter { !$0.noDisplay && $0.commandLine != nil }
                .prefix(limit)
                .map(\.id)
        )
    }
}

// MARK: - Storage

public extension DockLaunchers {

    static func defaultFileURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let configHome = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        return URL(fileURLWithPath: configHome)
            .appendingPathComponent("cacao", isDirectory: true)
            .appendingPathComponent("dock.json")
    }

    /// The saved launchers, or nil when none were saved or the file can't
    /// be read.
    static func load(from fileURL: URL = defaultFileURL()) -> DockLaunchers? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(DockLaunchers.self, from: data)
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

// MARK: - Dragging

/// A launcher being dragged along the dock to a new place: where it would
/// land, and how far the others move to make room.
public struct LauncherDrag: Equatable, Sendable {

    /// The dragged launcher's place before the drag.
    public var index: Int

    /// How many launchers there are.
    public var count: Int

    /// How far apart the launchers are: an icon's width and the space
    /// after it.
    public var slot: Double

    /// How far the pointer has gone along the dock since the drag began.
    public var translation: Double

    public init(index: Int, count: Int, slot: Double, translation: Double = 0) {
        self.index = index
        self.count = count
        self.slot = slot
        self.translation = translation
    }

    /// The place the launcher would take if it were dropped now.
    public var target: Int {
        guard slot > 0, count > 0 else { return index }
        let places = (translation / slot).rounded()
        return min(max(index + Int(places), 0), count - 1)
    }

    /// How far the launcher at a place is drawn from where it rests: the
    /// dragged one follows the pointer, as far as the dock's first and last
    /// places, and the ones it passed step aside.
    public func offset(at place: Int) -> Double {
        if place == index {
            return min(max(translation, Double(-index) * slot), Double(count - 1 - index) * slot)
        }
        let target = target
        if index < place, place <= target {
            return -slot
        }
        if target <= place, place < index {
            return slot
        }
        return 0
    }
}
