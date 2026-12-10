//
//  ThemedIcons.swift
//  CacaoShellKit
//
//  Icons by name for the shell: an app's from its desktop entry, a status
//  item's from what it names. They come from the desktop's icon theme, as
//  PNG files, which is what Cacao draws, or drawn to one from an SVG.
//

import CacaoIconTheme
import DBus
import Foundation

/// An icon's picture, read from an icon theme.
public struct ThemedIcon: Equatable, Sendable {

    /// The picture, as a PNG file's contents.
    public var png: Data

    /// The picture's pixels to the point, for the size it was asked at: a
    /// picture larger or smaller than asked is drawn at the size asked.
    public var scale: Double

    /// Whether the picture is a symbol, drawn in one color, to be shown in
    /// the color of the text around it.
    public var isSymbolic: Bool

    public init(png: Data, scale: Double, isSymbolic: Bool = false) {
        self.png = png
        self.scale = scale
        self.isSymbolic = isSymbolic
    }

    /// A PNG file's width and height in pixels, from its header.
    static func pixelSize(ofPNG data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data.prefix(24))
        guard bytes.count == 24,
              bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
              bytes[12...15].elementsEqual([0x49, 0x48, 0x44, 0x52]) else { return nil }
        func number(_ start: Int) -> Int {
            bytes[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        let width = number(16), height = number(20)
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }
}

/// The desktop's icons by name. Each process has one, `shared`, which
/// reads a theme once and remembers what it found.
public final class ThemedIcons: @unchecked Sendable {

    public static let shared = ThemedIcons()

    private struct Key: Hashable {
        var name: String
        var size: Int
        var scale: Int
        var folder: String?
    }

    private let lock = NSLock()

    private var name: String

    private let searchPaths: [String]

    /// The theme, and the same with a folder of an app's own ahead of it,
    /// each followed by the theme asked when it doesn't have an icon.
    private var themes: [String?: [IconTheme]] = [:]

    /// The theme asked for what the desktop's doesn't have: GNOME's.
    public static let fallbackThemeName = "Adwaita"

    private var found: [Key: ThemedIcon?] = [:]

    /// - Parameters:
    ///   - themeName: The theme to start with, until `setThemeName` or
    ///     `follow` says another.
    ///   - searchPaths: The folders themes are in.
    public init(
        themeName: String = AppearanceSettings().iconTheme,
        searchPaths: [String] = IconTheme.defaultSearchPaths
    ) {
        self.name = themeName
        self.searchPaths = searchPaths
    }

    /// The icon theme's name.
    public var themeName: String {
        lock.lock()
        defer { lock.unlock() }
        return name
    }

    /// Changes the theme. Returns whether it was another.
    @discardableResult
    public func setThemeName(_ themeName: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !themeName.isEmpty, themeName != name else { return false }
        name = themeName
        themes = [:]
        found = [:]
        return true
    }

    /// An icon by name, or by the path of a PNG file.
    ///
    /// - Parameters:
    ///   - name: The icon's name in the theme, as a desktop entry's `Icon`
    ///     or a status item's `IconName`.
    ///   - size: The size it's shown at, in points.
    ///   - scale: The screen's pixels to the point.
    ///   - folder: A folder of the app's own icons, asked before the
    ///     themes, as a status item's `IconThemePath`.
    public func icon(named name: String?, size: Int, scale: Int = 2, folder: String? = nil) -> ThemedIcon? {
        guard let name, !name.isEmpty, size > 0 else { return nil }
        let folder = folder.flatMap { $0.isEmpty ? nil : $0 }
        let key = Key(name: name, size: size, scale: scale, folder: folder)
        lock.lock()
        defer { lock.unlock() }
        if let known = found[key] {
            return known
        }
        let chain: [IconTheme]
        if let read = themes[folder] {
            chain = read
        } else {
            let paths = (folder.map { [$0] } ?? []) + searchPaths
            var read = [IconTheme(name: self.name, searchPaths: paths)]
            if self.name != Self.fallbackThemeName {
                read.append(IconTheme(name: Self.fallbackThemeName, searchPaths: paths))
            }
            chain = read
            themes[folder] = read
        }
        var icon: ThemedIcon?
        var file: IconTheme.Icon?
        // The name itself in either theme, before a less specific one.
        for fallbacks in [false, true] where file == nil {
            for theme in chain where file == nil {
                // The picture made for the screen, or else the one made
                // for a screen with a pixel to the point.
                file = theme.icon(named: name, size: size, scale: scale, fallbacks: fallbacks)
                    ?? theme.icon(named: name, size: size, scale: 1, fallbacks: fallbacks)
            }
        }
        // A picture the themes have only as an SVG, drawn at the screen's
        // size, where the system can draw one.
        var drawn: Data?
        if file == nil {
            for fallbacks in [false, true] where drawn == nil {
                for theme in chain where drawn == nil {
                    guard let vector = theme.icon(named: name, size: size, scale: scale, formats: [.svg], fallbacks: fallbacks),
                          let png = RenderedIcons.png(ofSVG: vector.path, pixels: size * scale) else { continue }
                    file = vector
                    drawn = png
                }
            }
        }
        if let file, let png = drawn ?? FileManager.default.contents(atPath: file.path),
           let pixels = ThemedIcon.pixelSize(ofPNG: png) {
            icon = ThemedIcon(
                png: png,
                scale: Double(max(pixels.width, pixels.height)) / Double(size),
                isSymbolic: file.path.hasSuffix("-symbolic.png") || file.path.hasSuffix("-symbolic.svg")
            )
        }
        found[key] = .some(icon)
        return icon
    }

    /// Follows the desktop's icon theme, from the settings portal: the
    /// theme's name as it is, then again each time it changes. The stream
    /// ends when the connection to the session bus does.
    public func follow() -> AsyncStream<String> {
        AsyncStream { continuation in
            let task = Task {
                guard let connection = try? await DBusConnection.connect(to: .session) else {
                    continuation.finish()
                    return
                }
                // Heard from before the first read, so no change is missed.
                let changes = try? await connection.signals(
                    interface: ShellDBus.portalSettingsInterface,
                    member: DBusMember(rawValue: "SettingChanged")!,
                    path: ShellDBus.portalPath
                )
                for method in ["ReadOne", "Read"] {
                    if let reply = try? await connection.callMethod(
                        destination: ShellDBus.portalName,
                        path: ShellDBus.portalPath,
                        interface: ShellDBus.portalSettingsInterface,
                        method: DBusMember(rawValue: method)!,
                        arguments: [.string(Self.namespace), .string(Self.key)]
                    ), case let .string(name)? = reply.first.flatMap(PortalValue.init) {
                        if self.setThemeName(name) {
                            continuation.yield(name)
                        }
                        break
                    }
                }
                if let changes {
                    for await message in changes {
                        guard message.arguments.count == 3,
                              case .string(Self.namespace) = message.arguments[0],
                              case .string(Self.key) = message.arguments[1],
                              case let .string(name)? = PortalValue(message.arguments[2]),
                              self.setThemeName(name) else { continue }
                        continuation.yield(name)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static let namespace = "org.gnome.desktop.interface"

    private static let key = "icon-theme"
}
