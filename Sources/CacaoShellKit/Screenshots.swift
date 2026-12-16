//
//  Screenshots.swift
//  CacaoShellKit
//

import Foundation

/// Where screenshots are saved, and what they're called, as on the Mac:
/// `Screenshot 2026-12-15 at 18.40.12.png`, in the Screenshots folder of
/// the user's Pictures.
public enum Screenshots {

    /// A screenshot's name, without its extension, for when it was taken,
    /// and for which of several screens it's of: `(1)`, `(2)` and so on.
    public static func name(at date: Date, screen: Int? = nil, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func digits(_ value: Int?, _ count: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, count - text.count)) + text
        }
        let day = "\(digits(parts.year, 4))-\(digits(parts.month, 2))-\(digits(parts.day, 2))"
        let time = "\(digits(parts.hour, 2)).\(digits(parts.minute, 2)).\(digits(parts.second, 2))"
        let name = "Screenshot \(day) at \(time)"
        return screen.map { "\(name) (\($0))" } ?? name
    }

    /// The folder screenshots are saved in: Screenshots in the user's
    /// Pictures, as `user-dirs.dirs` has it, or `~/Pictures`.
    public static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        // HOME first, as the XDG folders go by it.
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return picturesFolder(home: home, environment: environment).appendingPathComponent("Screenshots", isDirectory: true)
    }

    /// The user's Pictures folder, from `XDG_PICTURES_DIR` in
    /// `user-dirs.dirs`.
    static func picturesFolder(home: URL, environment: [String: String]) -> URL {
        let configuration = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".config")
        let file = configuration.appendingPathComponent("user-dirs.dirs")
        if let text = try? String(contentsOf: file, encoding: .utf8),
           let path = userDirectory("XDG_PICTURES_DIR", in: text, home: home) {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return home.appendingPathComponent("Pictures", isDirectory: true)
    }

    /// A directory in `user-dirs.dirs`, as `XDG_PICTURES_DIR="$HOME/Pictures"`.
    /// Nil when it isn't there, or is the home folder itself, which means
    /// it's turned off.
    static func userDirectory(_ key: String, in text: String, home: URL) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), line.hasPrefix(key + "=") else { continue }
            var value = String(line.dropFirst(key.count + 1))
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if value.hasPrefix("$HOME") {
                value = home.path + value.dropFirst("$HOME".count)
            }
            guard value.hasPrefix("/"),
                  URL(fileURLWithPath: value).standardizedFileURL.path != home.standardizedFileURL.path
            else { return nil }
            return value
        }
        return nil
    }

    /// A file in a folder by a name that isn't taken: the name, or with
    /// ` 2`, ` 3` and so on after it.
    public static func newFile(named name: String, extension pathExtension: String, in folder: URL) -> URL {
        var url = folder.appendingPathComponent(name + "." + pathExtension)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(number).\(pathExtension)")
            number += 1
        }
        return url
    }

    /// A rectangle of pixels.
    public struct PixelRect: Equatable, Sendable {
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// The pixels of a picture `scale` pixels a point that a rectangle in
    /// points covers, from the picture's top left: rounded out to whole
    /// pixels, and only what's in the picture. Nil when that's nothing.
    public static func pixels(
        covering rect: (x: Double, y: Double, width: Double, height: Double),
        scale: Double,
        pictureWidth: Int,
        pictureHeight: Int
    ) -> PixelRect? {
        let minX = rect.width < 0 ? rect.x + rect.width : rect.x
        let minY = rect.height < 0 ? rect.y + rect.height : rect.y
        let left = max(0, Int((minX * scale).rounded(.down)))
        let top = max(0, Int((minY * scale).rounded(.down)))
        let right = min(pictureWidth, Int(((minX + abs(rect.width)) * scale).rounded(.up)))
        let bottom = min(pictureHeight, Int(((minY + abs(rect.height)) * scale).rounded(.up)))
        guard right > left, bottom > top else { return nil }
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Some of a picture's pixels, four bytes each, rows packed.
    public static func crop(_ pixels: Data, width: Int, height: Int, to rect: PixelRect) -> Data {
        precondition(pixels.count >= width * height * 4, "The pixels must fill the picture")
        precondition(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= width && rect.y + rect.height <= height,
                     "The rectangle must be in the picture")
        var cropped = Data(capacity: rect.width * rect.height * 4)
        pixels.withUnsafeBytes { bytes in
            for row in rect.y ..< rect.y + rect.height {
                let start = (row * width + rect.x) * 4
                cropped.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes[start ..< start + rect.width * 4]))
            }
        }
        return cropped
    }
}
