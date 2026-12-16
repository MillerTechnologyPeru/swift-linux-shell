//
//  ScreenshotCommand.swift
//  CacaoScreenshot
//

import ArgumentParser

/// What CacaoScreenshot is asked to do, from its arguments.
///
/// With none it shows its toolbar, for Shift-Command-5: what to take,
/// where it goes and when. The Mac's other shortcuts start it with what
/// they take: `--screen` for Shift-Command-3, `--area` for
/// Shift-Command-4, each with `--clipboard` when Control is held.
struct ScreenshotCommand: ParsableCommand {

    static let configuration = CommandConfiguration(
        commandName: "CacaoScreenshot",
        abstract: "Takes screenshots of the screens, a window or an area.",
        discussion: """
            Screenshots are saved in Screenshots in your Pictures folder, named for when \
            they're taken, or copied to the clipboard.
            """
    )

    @Flag(name: .long, help: "Take every screen at once.")
    var screen = false

    @Flag(name: .long, help: "Choose an area to take. Space chooses a window instead.")
    var area = false

    @Flag(name: .long, help: "Choose a window to take. Space chooses an area instead.")
    var window = false

    @Flag(name: .long, help: "Copy the screenshot to the clipboard instead of saving it.")
    var clipboard = false

    @Flag(name: .long, help: "Show the pointer in the screenshot.")
    var pointer = false

    @Option(name: .long, help: "Seconds to wait before taking the screenshot.")
    var delay = 0

    @Option(name: .long, help: ArgumentHelp(
        "Save the screenshot here, as PNG, and tell no one.",
        discussion: "For the screenshot portal, which hands the file to the app that asked.",
        valueName: "path"
    ))
    var output: String?

    @Flag(name: .long, help: "Choose a color on the screen, and print it as red, green and blue, from 0 to 1.")
    var pickColor = false

    func validate() throws {
        guard [screen, area, window, pickColor].filter({ $0 }).count <= 1 else {
            throw ValidationError("Choose one of --screen, --area, --window and --pick-color.")
        }
        guard (0 ... 60).contains(delay) else {
            throw ValidationError("The delay is from 0 to 60 seconds.")
        }
        guard !(clipboard && output != nil) else {
            throw ValidationError("Choose --clipboard or --output, not both.")
        }
    }

    /// What's to be taken, or nil to choose from the toolbar.
    var mode: ScreenshotMode? {
        if screen { return .screen }
        if area { return .area }
        if window { return .window }
        if pickColor { return .color }
        return nil
    }

    /// Where the screenshot goes.
    var destination: ScreenshotDestination {
        if let output { return .file(output) }
        return clipboard ? .clipboard : .pictures
    }
}

/// What a screenshot is of.
enum ScreenshotMode: Hashable, Sendable {
    case screen
    case window
    case area
    /// One pixel's color, for the portal's PickColor.
    case color
}

/// Where a screenshot goes.
enum ScreenshotDestination: Hashable, Sendable {
    /// Screenshots in the user's Pictures, with a notification.
    case pictures
    case clipboard
    /// A file the caller named, silently.
    case file(String)
}
