//
//  ScreenCapture.swift
//  CacaoShellKit
//

import DBus
import Foundation

/// Screenshots, from the window server's interface,
/// `org.pureswift.Cacao.WindowServer1`: pictures of every screen, the
/// windows that are showing, a picture of one of them, and a screenshot
/// copied to the clipboard.
///
/// Only the programs listed in `screen-capture.allow` may call them, as
/// only they're offered the Wayland protocols that read the screens: the
/// window server looks up the caller's program by its process.
///
/// A picture is handed over as a file in `$XDG_RUNTIME_DIR`, which the
/// caller reads and removes: four bytes a pixel, blue first, with
/// premultiplied alpha, row after row from the top, and nothing else.
public enum ScreenCapture {

    /// Takes a picture of every screen that's on, at its next frame: `b
    /// with_pointer`, and `a(ssiiiiii)`, each screen's name, its picture's
    /// file, its frame in the layout, in points, and the picture's size in
    /// pixels.
    public static let captureScreens = DBusMember(rawValue: "CaptureScreens")!

    /// The windows showing on the current space, frontmost first:
    /// `a(ussiiii)`, each one's number, app ID, title and frame in the
    /// layout, in points.
    public static let listWindows = DBusMember(rawValue: "ListWindows")!

    /// Takes a picture of a window's frame, by its number, or the focused
    /// window's for 0: `u id`, and `sii`, the picture's file and size in
    /// pixels. Hidden windows are pictured all the same.
    public static let captureWindow = DBusMember(rawValue: "CaptureWindow")!

    /// Puts a PNG on the clipboard, as the window server's own, so it stays
    /// there after the caller has gone: `s path`, a file in `directory`,
    /// which the window server reads and removes.
    public static let copyPicture = DBusMember(rawValue: "CopyPicture")!

    public static let captureScreensSignature = DBusSignature(rawValue: "a(ssiiiiii)")!
    public static let listWindowsSignature = DBusSignature(rawValue: "a(ussiiii)")!
    public static let captureWindowSignature = DBusSignature(rawValue: "sii")!

    /// A rectangle in the layout, in points.
    public struct Frame: Equatable, Hashable, Sendable {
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

        public func contains(x px: Int, y py: Int) -> Bool {
            px >= x && py >= y && px < x + width && py < y + height
        }
    }

    /// A picture in a file, as the window server hands it over.
    public struct Picture: Equatable, Sendable {
        public var path: String
        public var width: Int
        public var height: Int

        public init(path: String, width: Int, height: Int) {
            self.path = path
            self.width = width
            self.height = height
        }
    }

    /// A screen's picture, and where the screen is.
    public struct Screen: Equatable, Sendable {
        public var name: String
        public var frame: Frame
        public var picture: Picture

        public init(name: String, frame: Frame, picture: Picture) {
            self.name = name
            self.frame = frame
            self.picture = picture
        }

        /// Pixels a point.
        public var scale: Double {
            frame.width > 0 ? Double(picture.width) / Double(frame.width) : 1
        }
    }

    /// A window that's showing.
    public struct Window: Equatable, Sendable, Identifiable {
        public var id: UInt32
        public var appID: String
        public var title: String
        public var frame: Frame

        public init(id: UInt32, appID: String, title: String, frame: Frame) {
            self.id = id
            self.appID = appID
            self.title = title
            self.frame = frame
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The reply wasn't the interface's.
        case unexpectedReply
        /// The picture's file was missing or short.
        case unreadablePicture
    }

    // MARK: Arguments

    private static let frameTypes: [DBusSignature.ValueType] = [.int32, .int32, .int32, .int32]

    private static func frameArguments(_ frame: Frame) -> [DBusMessageArgument] {
        [
            .int32(Int32(clamping: frame.x)), .int32(Int32(clamping: frame.y)),
            .int32(Int32(clamping: frame.width)), .int32(Int32(clamping: frame.height)),
        ]
    }

    private static func frame(_ fields: ArraySlice<DBusMessageArgument>) -> Frame? {
        let fields = Array(fields)
        guard fields.count == 4, case let .int32(x) = fields[0], case let .int32(y) = fields[1],
              case let .int32(width) = fields[2], case let .int32(height) = fields[3]
        else { return nil }
        return Frame(x: Int(x), y: Int(y), width: Int(width), height: Int(height))
    }

    public static func arguments(for screens: [Screen]) -> [DBusMessageArgument] {
        let type = DBusSignature.ValueType.struct(.init([.string, .string] + frameTypes + [.int32, .int32])!)
        let list = screens.compactMap { screen in
            DBusMessageArgument.Structure(
                [.string(screen.name), .string(screen.picture.path)] + frameArguments(screen.frame)
                    + [.int32(Int32(clamping: screen.picture.width)), .int32(Int32(clamping: screen.picture.height))]
            ).map(DBusMessageArgument.struct)
        }
        return [.array(DBusMessageArgument.Array(type: type, list)!)]
    }

    public static func screens(_ arguments: [DBusMessageArgument]) -> [Screen]? {
        guard case let .array(list)? = arguments.first else { return nil }
        return list.compactMap { element in
            guard case let .struct(structure) = element else { return nil }
            let fields = Array(structure)
            guard fields.count == 8, case let .string(name) = fields[0], case let .string(path) = fields[1],
                  let frame = frame(fields[2..<6]),
                  case let .int32(width) = fields[6], case let .int32(height) = fields[7]
            else { return nil }
            return Screen(name: name, frame: frame, picture: Picture(path: path, width: Int(width), height: Int(height)))
        }
    }

    public static func arguments(for windows: [Window]) -> [DBusMessageArgument] {
        let type = DBusSignature.ValueType.struct(.init([.uint32, .string, .string] + frameTypes)!)
        let list = windows.compactMap { window in
            DBusMessageArgument.Structure(
                [.uint32(window.id), .string(window.appID), .string(window.title)] + frameArguments(window.frame)
            ).map(DBusMessageArgument.struct)
        }
        return [.array(DBusMessageArgument.Array(type: type, list)!)]
    }

    public static func windows(_ arguments: [DBusMessageArgument]) -> [Window]? {
        guard case let .array(list)? = arguments.first else { return nil }
        return list.compactMap { element in
            guard case let .struct(structure) = element else { return nil }
            let fields = Array(structure)
            guard fields.count == 7, case let .uint32(id) = fields[0], case let .string(appID) = fields[1],
                  case let .string(title) = fields[2], let frame = frame(fields[3..<7])
            else { return nil }
            return Window(id: id, appID: appID, title: title, frame: frame)
        }
    }

    public static func arguments(for picture: Picture) -> [DBusMessageArgument] {
        [.string(picture.path), .int32(Int32(clamping: picture.width)), .int32(Int32(clamping: picture.height))]
    }

    public static func picture(_ arguments: [DBusMessageArgument]) -> Picture? {
        guard arguments.count == 3, case let .string(path) = arguments[0],
              case let .int32(width) = arguments[1], case let .int32(height) = arguments[2]
        else { return nil }
        return Picture(path: path, width: Int(width), height: Int(height))
    }

    // MARK: Calls

    /// Takes a picture of every screen.
    public static func captureScreens(withPointer: Bool, on connection: DBusConnection) async throws -> [Screen] {
        let reply = try await call(captureScreens, [.boolean(withPointer)], on: connection)
        guard let screens = screens(reply) else { throw Failure.unexpectedReply }
        return screens
    }

    /// The windows showing, frontmost first.
    public static func windows(on connection: DBusConnection) async throws -> [Window] {
        let reply = try await call(listWindows, [], on: connection)
        guard let windows = windows(reply) else { throw Failure.unexpectedReply }
        return windows
    }

    /// Takes a picture of a window, or of the focused one for 0.
    public static func captureWindow(_ id: UInt32, on connection: DBusConnection) async throws -> Picture {
        let reply = try await call(captureWindow, [.uint32(id)], on: connection)
        guard let picture = picture(reply) else { throw Failure.unexpectedReply }
        return picture
    }

    /// Puts a PNG on the clipboard.
    public static func copy(png: Data, on connection: DBusConnection) async throws {
        let url = try newFile(extension: "png")
        try png.write(to: url)
        do {
            try await call(copyPicture, [.string(url.path)], on: connection)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    @discardableResult
    private static func call(
        _ method: DBusMember,
        _ arguments: [DBusMessageArgument],
        on connection: DBusConnection
    ) async throws -> [DBusMessageArgument] {
        try await connection.callMethod(
            destination: ShellDBus.windowServerName,
            path: ShellDBus.windowServerPath,
            interface: ShellDBus.windowServerInterface,
            method: method,
            arguments: arguments
        )
    }

    // MARK: Files

    /// The directory the window server hands pictures over in.
    public static var directory: URL {
        let runtime = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: runtime).appendingPathComponent("cacao-screen-capture", isDirectory: true)
    }

    /// Writes a picture's pixels, four bytes each, blue first, to a new file
    /// only the user can read. For the window server.
    public static func write(
        _ pixels: UnsafeRawBufferPointer,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) throws -> Picture {
        let rowLength = width * 4
        var data = Data(capacity: rowLength * height)
        for row in 0..<height {
            data.append(contentsOf: UnsafeRawBufferPointer(rebasing: pixels[(row * bytesPerRow)..<(row * bytesPerRow + rowLength)]))
        }
        let url = try newFile(extension: "bgra")
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return Picture(path: url.path, width: width, height: height)
    }

    /// A new file's place in `directory`, which is made, for only the user.
    private static func newFile(extension pathExtension: String) throws -> URL {
        let directory = directory
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory.appendingPathComponent(UUID().uuidString + "." + pathExtension)
    }

    /// Whether a file is one handed over in `directory`.
    public static func isHandedOver(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
            == directory.standardizedFileURL.path
    }

    /// Reads a file handed over, and removes it.
    public static func takeFile(_ path: String) throws -> Data {
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard isHandedOver(path) else { throw Failure.unreadablePicture }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// Reads a picture and removes its file: premultiplied pixels, four
    /// bytes each, red first, as images take them.
    public static func read(_ picture: Picture) throws -> Data {
        // Only files the window server writes are read.
        var data = try takeFile(picture.path)
        guard picture.width > 0, picture.height > 0, data.count == picture.width * picture.height * 4 else {
            throw Failure.unreadablePicture
        }
        data.withUnsafeMutableBytes { bytes in
            var index = 0
            while index < bytes.count {
                bytes.swapAt(index, index + 2)
                index += 4
            }
        }
        return data
    }
}
