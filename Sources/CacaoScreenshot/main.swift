//
//  main.swift
//  CacaoScreenshot
//
//  The screenshot tools: started by the screenshot shortcuts, and by the
//  screenshot portal for apps that ask.
//
//  The window server takes the pictures, for programs allowed to ask it.
//  This chooses what's taken, on an overlay, and saves it in Screenshots in
//  the user's Pictures, with a notification, copies it to the clipboard, or
//  writes it where the portal asked.
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// Runs async work from the main thread, which waits for it: the window
/// server and the bus are reached on other threads.
func blocking<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
    let outcome = Outcome<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            outcome.result = .success(try await body())
        } catch {
            outcome.result = .failure(error)
        }
        done.signal()
    }
    done.wait()
    return try outcome.result!.get()
}

/// What async work came to, handed from its thread to the waiting one.
final class Outcome<T: Sendable>: @unchecked Sendable {
    var result: Result<T, Error>?
}

func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data("CacaoScreenshot: \(error)\n".utf8))
    exit(1)
}

let command = ScreenshotCommand.parseOrExit()

let session: ScreenshotSession
do {
    session = try blocking { try await ScreenshotSession.start(destination: command.destination) }
} catch ScreenshotSession.Failure.alreadyRunning {
    exit(0)
} catch {
    fail(error)
}

/// Waits some seconds, as the timer has it.
func wait(_ seconds: Int) {
    if seconds > 0 {
        Thread.sleep(forTimeInterval: TimeInterval(seconds))
    }
}

/// Delivers the shots, and says where they went.
func deliver(_ shots: [Shot], with session: ScreenshotSession) {
    do {
        let saved = try blocking { try await session.deliver(shots) }
        if session.destination == .pictures {
            try blocking { await session.announce(saved) }
        }
    } catch {
        fail(error)
    }
}

/// The screens' pictures, all of them.
func screens(withPointer: Bool) -> [ScreenShot] {
    do {
        return try blocking { try await session.screens(withPointer: withPointer) }
    } catch {
        fail(error)
    }
}

if command.mode == .screen {
    wait(command.delay)
    deliver(screens(withPointer: command.pointer).map(\.shot), with: session)
    exit(0)
}

// The screens as they are now, to take an area of and pick colors from
// without the overlay, and the windows to choose from.
let before = screens(withPointer: command.pointer)
let windows = (try? blocking { try await session.windows() }) ?? []

let model = OverlayModel.shared
model.mode = command.mode ?? .area
model.showsToolbar = command.mode == nil
model.copiesToClipboard = command.clipboard
model.showsPointer = command.pointer
model.delay = command.delay
model.screen = before[0].frame
model.windows = windows

ScreenshotOverlayApp.main()

// The overlay has gone.
let choice = model.currentChoiceMade
let destination: ScreenshotDestination = command.output.map(ScreenshotDestination.file)
    ?? (model.copiesToClipboard ? .clipboard : .pictures)
let delivering = ScreenshotSession(connection: session.connection, destination: destination)

switch choice {
case .cancel:
    exit(0)
case .screen:
    // Once the overlay is off the screens.
    wait(model.delay)
    Thread.sleep(forTimeInterval: 0.2)
    deliver(screens(withPointer: model.showsPointer).map(\.shot), with: delivering)
case let .area(rect) where command.mode == .color:
    let main = before[0].shot
    let x = min(max(0, Int((rect.minX * main.scale).rounded(.down))), main.width - 1)
    let y = min(max(0, Int((rect.minY * main.scale).rounded(.down))), main.height - 1)
    let index = (y * main.width + x) * 4
    let rgba = (0 ..< 4).map { Double(main.pixels[main.pixels.startIndex + index + $0]) }
    // Unpremultiplied, though screens are opaque.
    let alpha = rgba[3] > 0 ? rgba[3] : 255
    print(String(format: "%.6f %.6f %.6f", rgba[0] / alpha, rgba[1] / alpha, rgba[2] / alpha))
case let .area(rect):
    var main = before[0]
    if model.delay > 0 || model.showsPointer != command.pointer {
        wait(model.delay)
        Thread.sleep(forTimeInterval: 0.2)
        main = screens(withPointer: model.showsPointer)[0]
    }
    let shot = main.shot
    guard let pixels = Screenshots.pixels(
        covering: (Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)),
        scale: shot.scale,
        pictureWidth: shot.width,
        pictureHeight: shot.height
    ) else { exit(0) }
    let cropped = Shot(
        pixels: Screenshots.crop(shot.pixels, width: shot.width, height: shot.height, to: pixels),
        width: pixels.width,
        height: pixels.height,
        scale: shot.scale
    )
    deliver([cropped], with: delivering)
case let .window(window):
    wait(model.delay)
    do {
        let shot = try blocking { try await delivering.window(window) }
        deliver([shot], with: delivering)
    } catch {
        fail(error)
    }
}
exit(0)
