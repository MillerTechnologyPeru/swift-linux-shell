//
//  DockLaunchers.swift
//  CacaoShellKit
//

import Foundation

/// The apps kept in the dock: their desktop file IDs, in the dock's order,
/// kept in `$XDG_CONFIG_HOME/cacao/dock.json`.
///
/// Until the user keeps or removes an app there's no file, and the dock
/// shows `defaults(among:limit:)`.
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
