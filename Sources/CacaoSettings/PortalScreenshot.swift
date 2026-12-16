//
//  PortalScreenshot.swift
//  CacaoSettings
//

import CacaoShellKit
import DBus
import Foundation

/// The portal backend's screenshots, `org.freedesktop.impl.portal.Screenshot`,
/// version 2: for apps that ask xdg-desktop-portal for a screenshot or for a
/// color on the screen.
///
/// CacaoScreenshot takes them, as the screenshot shortcuts do, and is the
/// program the window server lets take pictures. An app with leave to take
/// screenshots without asking, as the portal's permission store says, gets
/// the whole screen; any other gets the toolbar, and the user chooses what
/// it gets, or that it gets nothing.
enum PortalScreenshot {

    static let interface = DBusInterface(rawValue: "org.freedesktop.impl.portal.Screenshot")!

    /// The portal's responses.
    enum Response: UInt32 {
        case success = 0
        case cancelled = 1
        case other = 2
    }

    /// CacaoScreenshot, beside this program, or wherever `PATH` has it.
    static var screenshotTool: URL {
        let beside = URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .appendingPathComponent("CacaoScreenshot")
        if FileManager.default.isExecutableFile(atPath: beside.path) {
            return beside
        }
        return URL(fileURLWithPath: "/usr/bin/CacaoScreenshot")
    }

    static func implementation() -> DBusInterfaceImplementation {
        let request = DBusSignature(rawValue: "ossa{sv}")!
        let reply = DBusSignature(rawValue: "ua{sv}")!
        return DBusInterfaceImplementation(
            name: interface,
            methods: [
                .init(
                    name: DBusMember(rawValue: "Screenshot")!,
                    inputSignature: request,
                    outputSignature: reply,
                    inputNames: ["handle", "app_id", "parent_window", "options"],
                    outputNames: ["response", "results"]
                ) { call in
                    let options = Self.options(call.arguments)
                    let asks = options["interactive"] == true || options["permission_store_checked"] != true
                    let (response, uri) = await screenshot(asking: asks)
                    var results: [DBusMessageArgument.Dictionary.Entry] = []
                    if let uri {
                        results.append(.init(key: .string("uri"), value: .variant(.init(.string(uri)))))
                    }
                    return [.uint32(response.rawValue), try Self.dictionary(results)]
                },
                .init(
                    name: DBusMember(rawValue: "PickColor")!,
                    inputSignature: request,
                    outputSignature: reply,
                    inputNames: ["handle", "app_id", "parent_window", "options"],
                    outputNames: ["response", "results"]
                ) { _ in
                    let (response, color) = await pickColor()
                    var results: [DBusMessageArgument.Dictionary.Entry] = []
                    if let color, let structure = DBusMessageArgument.Structure(color.map(DBusMessageArgument.double)) {
                        results.append(.init(key: .string("color"), value: .variant(.init(.struct(structure)))))
                    }
                    return [.uint32(response.rawValue), try Self.dictionary(results)]
                },
            ],
            properties: [
                .init(name: "version", type: .uint32, get: { .uint32(2) }),
            ]
        )
    }

    /// The booleans among a request's options.
    static func options(_ arguments: [DBusMessageArgument]) -> [String: Bool] {
        guard arguments.count == 4, case let .dictionary(entries) = arguments[3] else { return [:] }
        var options: [String: Bool] = [:]
        for entry in entries {
            var value = entry.value
            if case let .variant(variant) = value {
                value = variant.element
            }
            if let key = entry.key.stringValue, case let .boolean(isOn) = value {
                options[key] = isOn
            }
        }
        return options
    }

    private static func dictionary(_ entries: [DBusMessageArgument.Dictionary.Entry]) throws -> DBusMessageArgument {
        guard let dictionary = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, entries) else {
            throw DBusError(name: .failed, message: "The results couldn't be made")
        }
        return .dictionary(dictionary)
    }

    /// Takes a screenshot into Screenshots, as the shortcuts name it, and
    /// returns its URI. With `asking`, the user chooses on the toolbar.
    static func screenshot(asking: Bool) async -> (Response, String?) {
        let folder = Screenshots.folder()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            log("Screenshots can't be saved in \(folder.path): \(error)")
            return (.other, nil)
        }
        let file = Screenshots.newFile(named: Screenshots.name(at: Date()), extension: "png", in: folder)
        let arguments = (asking ? [] : ["--screen"]) + ["--output", file.path]
        guard let status = await run(arguments).status else { return (.other, nil) }
        guard status == 0 else { return (.other, nil) }
        // The user gave up.
        guard FileManager.default.fileExists(atPath: file.path) else { return (.cancelled, nil) }
        return (.success, file.absoluteString)
    }

    /// Has the user click a color on the screen.
    static func pickColor() async -> (Response, [Double]?) {
        let (status, output) = await run(["--pick-color"])
        guard status == 0 else { return (.other, nil) }
        let color = output.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard color.count == 3 else { return (.cancelled, nil) }
        return (.success, color)
    }

    /// Runs CacaoScreenshot to its end: how it ended, nil when it couldn't
    /// start, and what it printed.
    private static func run(_ arguments: [String]) async -> (status: Int32?, output: String) {
        let process = Process()
        process.executableURL = screenshotTool
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        let ended = AsyncStream<Int32>.makeStream()
        process.terminationHandler = { process in
            ended.continuation.yield(process.terminationStatus)
            ended.continuation.finish()
        }
        do {
            try process.run()
        } catch {
            log("Could not run \(screenshotTool.path): \(error)")
            return (nil, "")
        }
        // Read as it's written, so a full pipe never holds it up.
        let printed = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }
        var status: Int32?
        for await value in ended.stream {
            status = value
        }
        let text = String(decoding: await printed.value, as: UTF8.self)
        return (status, text)
    }
}
