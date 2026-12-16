//
//  ScreenshotSession.swift
//  CacaoScreenshot
//

import CacaoShellKit
import DBus
import Foundation
import Silica
import SilicaCairo

/// A picture taken, as images take their pixels: four bytes each, red
/// first, premultiplied, rows packed from the top.
struct Shot: Sendable {
    var pixels: Data
    var width: Int
    var height: Int
    /// Pixels a point.
    var scale: Double
}

/// A screen's picture, and where the screen is.
struct ScreenShot: Sendable {
    var name: String
    var frame: ScreenCapture.Frame
    var shot: Shot
}

/// Takes screenshots from the window server, and saves or copies them.
struct ScreenshotSession: Sendable {

    enum Failure: Error, CustomStringConvertible {
        case alreadyRunning
        case noScreens
        case unencodable

        var description: String {
            switch self {
            case .alreadyRunning: "Screenshots are already being taken."
            case .noScreens: "No screen could be taken."
            case .unencodable: "The screenshot couldn't be made a PNG."
            }
        }
    }

    /// One at a time: the shortcuts pressed again while one is open do
    /// nothing.
    static let busName = DBusBusName(rawValue: "org.pureswift.Cacao.Screenshot")!

    let connection: DBusConnection

    let destination: ScreenshotDestination

    /// Connects to the session bus, as the only one taking screenshots.
    static func start(destination: ScreenshotDestination) async throws -> ScreenshotSession {
        let connection = try await DBusConnection.connect(to: .session)
        let result = try await connection.requestName(busName, flags: .doNotQueue)
        guard result == .primaryOwner else {
            await connection.close()
            throw Failure.alreadyRunning
        }
        return ScreenshotSession(connection: connection, destination: destination)
    }

    // MARK: Taking

    /// Every screen, the one with the menu bar first.
    func screens(withPointer: Bool) async throws -> [ScreenShot] {
        let screens = try await ScreenCapture.captureScreens(withPointer: withPointer, on: connection)
        var shots: [ScreenShot] = []
        for screen in screens {
            // Each file is read, and removed, whether or not the others are.
            if let pixels = try? ScreenCapture.read(screen.picture) {
                shots.append(ScreenShot(
                    name: screen.name,
                    frame: screen.frame,
                    shot: Shot(pixels: pixels, width: screen.picture.width, height: screen.picture.height, scale: screen.scale)
                ))
            }
        }
        guard !shots.isEmpty else { throw Failure.noScreens }
        return shots
    }

    /// The windows showing, frontmost first.
    func windows() async throws -> [ScreenCapture.Window] {
        try await ScreenCapture.windows(on: connection)
    }

    /// A window's frame, title bar and all, whatever is over it.
    func window(_ window: ScreenCapture.Window) async throws -> Shot {
        let picture = try await ScreenCapture.captureWindow(window.id, on: connection)
        let pixels = try ScreenCapture.read(picture)
        let scale = window.frame.width > 0 ? Double(picture.width) / Double(window.frame.width) : 1
        return Shot(pixels: pixels, width: picture.width, height: picture.height, scale: scale)
    }

    // MARK: Delivering

    /// Saves the shots, copies the first to the clipboard, or writes it to
    /// the file asked for, and returns where they went.
    @discardableResult
    func deliver(_ shots: [Shot], at date: Date = Date()) async throws -> [URL] {
        guard !shots.isEmpty else { return [] }
        switch destination {
        case .clipboard:
            try await ScreenCapture.copy(png: try Self.png(shots[0]), on: connection)
            return []
        case let .file(path):
            let url = URL(fileURLWithPath: path)
            try Self.png(shots[0]).write(to: url, options: .atomic)
            return [url]
        case .pictures:
            let folder = Screenshots.folder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved: [URL] = []
            for (index, shot) in shots.enumerated() {
                let name = Screenshots.name(at: date, screen: shots.count > 1 ? index + 1 : nil)
                let url = Screenshots.newFile(named: name, extension: "png", in: folder)
                try Self.png(shot).write(to: url, options: .withoutOverwriting)
                saved.append(url)
            }
            return saved
        }
    }

    /// The shot as a PNG, as many pixels a point as it has.
    static func png(_ shot: Shot) throws -> Data {
        registerBackend
        let image = Silica.Image(width: shot.width, height: shot.height, bytesPerRow: shot.width * 4, data: shot.pixels)
        guard let png = image.pngData() else { throw Failure.unencodable }
        return png
    }

    private static let registerBackend: Void = CairoBackend.register()

    // MARK: Telling

    private static let notifications = (
        name: DBusBusName(rawValue: "org.freedesktop.Notifications")!,
        path: DBusObjectPath(rawValue: "/org/freedesktop/Notifications")!,
        interface: DBusInterface(rawValue: "org.freedesktop.Notifications")!
    )

    /// Says where screenshots were saved, and shows them in Files if the
    /// notification is clicked, while it's showing.
    func announce(_ saved: [URL]) async {
        guard let first = saved.first else { return }
        let summary = saved.count == 1 ? "Screenshot Saved" : "\(saved.count) Screenshots Saved"
        let body = saved.count == 1
            ? "\(first.lastPathComponent) is in Screenshots."
            : "They're in Screenshots."
        let names = Self.notifications
        guard let signals = try? await connection.signals(
                  matching: DBusMatchRule(type: .signal, interface: names.interface, path: names.path)),
              let reply = try? await connection.callMethod(
                  destination: names.name, path: names.path, interface: names.interface,
                  method: DBusMember(rawValue: "Notify")!,
                  arguments: [
                      .string("Screenshot"), .uint32(0), .string("applets-screenshooter"),
                      .string(summary), .string(body),
                      .array(DBusMessageArgument.Array(type: .string, [
                          .string("default"), .string("Show in Files"),
                          .string("show"), .string("Show in Files"),
                      ])!),
                      .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [
                          .init(key: .string("suppress-sound"), value: .variant(.init(.boolean(false)))),
                      ])!),
                      .int32(-1),
                  ]),
              case let .uint32(id)? = reply.first
        else { return }
        // Long enough to be clicked as it shows.
        let waiting = Task {
            for await signal in signals {
                guard case let .uint32(which)? = signal.arguments.first, which == id else { continue }
                if signal.member?.rawValue == "ActionInvoked" {
                    AppLauncher.run(command: "files " + Self.quoted(first.deletingLastPathComponent().path))
                }
                return
            }
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(15))
            waiting.cancel()
        }
        await waiting.value
        timeout.cancel()
    }

    /// A path for the shell, in single quotes.
    static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
