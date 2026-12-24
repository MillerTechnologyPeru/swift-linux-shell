//
//  AuthenticationHelper.swift
//  CacaoShellKit
//

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// polkit's helper, which checks a user's password for one request and
/// tells polkit itself when it's right. It runs as root, so the agent never
/// has to: the agent only passes on what PAM asks and what the user types.
///
/// One helper is one try. After `failure`, start another to ask again.
public final class AuthenticationHelper: @unchecked Sendable {

    /// What the helper says, a line at a time.
    public enum Event: Equatable, Sendable {
        /// PAM asks for something: a password, when it's secret.
        case prompt(String, isSecret: Bool)
        /// Something for the user to read.
        case info(String)
        /// Something that went wrong, for the user to read.
        case error(String)
        /// The user is who they say, and polkit knows.
        case success
        /// They aren't, or the helper couldn't check.
        case failure
    }

    /// Where distributions put the helper.
    public static let paths = [
        "/usr/lib/polkit-1/polkit-agent-helper-1",
        "/usr/libexec/polkit-agent-helper-1",
        "/usr/lib/policykit-1/polkit-agent-helper-1",
        "/usr/lib/polkit-agent-helper-1",
        "/usr/local/libexec/polkit-agent-helper-1",
    ]

    /// The helper on this system, if polkit is installed.
    public static var path: String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// What the helper says, ending after `success` or `failure`.
    public let events: AsyncStream<Event>

    private let continuation: AsyncStream<Event>.Continuation

    private let process = Process()

    private let input = Pipe()

    private let output = Pipe()

    private let lock = NSLock()

    /// What's been read of a line that hasn't ended.
    private var pending = [UInt8]()

    private var isOver = false

    /// Starts the helper for a user and a request.
    ///
    /// - Parameter path: The helper to run. Tests give a stand-in.
    public init(user: String, cookie: String, path: String) throws {
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
        // Writing to a helper that has exited mustn't end this process.
        signal(SIGPIPE, SIG_IGN)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [user]
        process.standardInput = input
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            continuation.finish()
            throw error
        }
        // The helper has its ends of the pipes now. With this process's
        // copies closed, the helper's exit ends what's read from it.
        try? output.fileHandleForWriting.close()
        try? input.fileHandleForReading.close()
        listen()
        // The helper reads the request's cookie first.
        write(cookie)
    }

    deinit {
        stop()
    }

    /// Answers the last prompt.
    public func answer(_ text: String) {
        write(Self.escape(text))
    }

    /// Ends the try, if it's still going.
    public func stop() {
        if process.isRunning {
            process.terminate()
        }
        continuation.finish()
    }

    /// Reads what the helper says, on a thread of its own, until it exits
    /// or this is gone.
    ///
    /// It's a thread rather than a `readabilityHandler` because Swift 6.4's
    /// Dispatch can crash when the other end of a pipe it watches closes,
    /// as every helper's does: it goes on using its record of the pipe
    /// after telling the handler, which may have freed it by then.
    private func listen() {
        let reading = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            while true {
                let data = reading.availableData
                guard let self else { return }
                if data.isEmpty {
                    // Gone without an answer.
                    return self.end(.failure)
                }
                self.read([UInt8](data))
            }
        }
    }

    private func write(_ line: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    private func read(_ bytes: [UInt8]) {
        var lines = [[UInt8]]()
        lock.lock()
        pending += bytes
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(Array(pending[..<end]))
            pending.removeSubrange(...end)
        }
        lock.unlock()
        for line in lines {
            guard let event = Self.event(line: String(decoding: line, as: UTF8.self)) else { continue }
            switch event {
            case .success, .failure:
                end(event)
            case .prompt, .info, .error:
                continuation.yield(event)
            }
        }
    }

    /// The last event, once.
    private func end(_ event: Event) {
        lock.lock()
        let wasOver = isOver
        isOver = true
        lock.unlock()
        guard !wasOver else { return }
        continuation.yield(event)
        continuation.finish()
    }
}

// MARK: - The helper's lines

public extension AuthenticationHelper {

    /// What one of the helper's lines says, or nil for one that isn't
    /// known.
    static func event(line: String) -> Event? {
        let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
        let word = line.prefix { $0 != " " }
        let text = unescape(String(line.dropFirst(word.count).drop { $0 == " " }))
        switch word {
        case "PAM_PROMPT_ECHO_OFF":
            return .prompt(text, isSecret: true)
        case "PAM_PROMPT_ECHO_ON":
            return .prompt(text, isSecret: false)
        case "PAM_TEXT_INFO":
            return .info(text)
        case "PAM_ERROR_MSG":
            return .error(text)
        case "SUCCESS":
            return .success
        case "FAILURE":
            return .failure
        default:
            return nil
        }
    }

    /// A prompt as the field's placeholder: `Password: ` is `Password`.
    static func label(prompt: String) -> String {
        var label = prompt.trimmingCharacters(in: .whitespaces)
        if label.hasSuffix(":") {
            label.removeLast()
        }
        return label.trimmingCharacters(in: .whitespaces)
    }

    /// An answer as the helper reads it: on one line, with backslashes
    /// doubled, because it undoes C escapes in what it reads.
    static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            default: escaped.append(character)
            }
        }
        return escaped
    }

    /// The helper's text with its C escapes undone. It writes every byte
    /// outside ASCII as three octal digits, so the bytes are put back
    /// together before they're read as text.
    static func unescape(_ text: String) -> String {
        var bytes = [UInt8]()
        var iterator = text.utf8.makeIterator()
        while let byte = iterator.next() {
            guard byte == UInt8(ascii: "\\") else {
                bytes.append(byte)
                continue
            }
            guard var next = iterator.next() else {
                bytes.append(byte)
                break
            }
            switch next {
            case UInt8(ascii: "n"): bytes.append(UInt8(ascii: "\n"))
            case UInt8(ascii: "t"): bytes.append(UInt8(ascii: "\t"))
            case UInt8(ascii: "r"): bytes.append(UInt8(ascii: "\r"))
            case UInt8(ascii: "b"): bytes.append(8)
            case UInt8(ascii: "f"): bytes.append(12)
            case UInt8(ascii: "v"): bytes.append(11)
            case UInt8(ascii: "0") ... UInt8(ascii: "7"):
                // Up to three octal digits.
                var value = 0
                var count = 0
                var after: UInt8?
                while true {
                    value = value * 8 + Int(next - UInt8(ascii: "0"))
                    count += 1
                    guard count < 3, let digit = iterator.next() else { break }
                    guard (UInt8(ascii: "0") ... UInt8(ascii: "7")).contains(digit) else {
                        after = digit
                        break
                    }
                    next = digit
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
                if let after {
                    // What stopped the digits is text of its own, unless
                    // it starts another escape; the helper never writes
                    // one right after fewer than three digits.
                    bytes.append(after)
                }
            default:
                // A backslash or a quote, as itself.
                bytes.append(next)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
