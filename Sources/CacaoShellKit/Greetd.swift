//
//  Greetd.swift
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

/// What a login screen asks greetd, the login manager: to log someone in,
/// answer what PAM asks, and start their session.
///
/// greetd runs the login screen as its greeter, with `GREETD_SOCK` naming
/// the socket to ask on. Each message is JSON after its length, four bytes
/// in the computer's own byte order.
public enum GreetdRequest: Equatable, Sendable {
    /// Starts logging a user in.
    case createSession(username: String)
    /// Answers the last question, or acknowledges a message that asked
    /// nothing.
    case postAuthMessageResponse(String?)
    /// Starts the session of the user who's logged in, once this greeter
    /// exits.
    case startSession(command: [String], environment: [String])
    /// Gives up on logging in, as after a wrong password.
    case cancelSession

    /// The request as JSON.
    public var json: Data {
        var object: [String: Any]
        switch self {
        case let .createSession(username):
            object = ["type": "create_session", "username": username]
        case let .postAuthMessageResponse(response):
            object = ["type": "post_auth_message_response"]
            if let response {
                object["response"] = response
            }
        case let .startSession(command, environment):
            object = ["type": "start_session", "cmd": command, "env": environment]
        case .cancelSession:
            object = ["type": "cancel_session"]
        }
        // Strings and arrays of them always make JSON.
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

/// What greetd answers.
public enum GreetdResponse: Equatable, Sendable {

    /// What a message from PAM is.
    public enum Message: String, Equatable, Sendable {
        /// A question whose answer is shown as it's typed.
        case visible
        /// A question whose answer is hidden: a password.
        case secret
        /// Something to read.
        case info
        /// Something that went wrong, to read.
        case error
    }

    /// Done: the user is logged in, or the session will start.
    case success
    /// PAM asks or says something.
    case authMessage(Message, String)
    /// It didn't work. `isAuthentication` is so for a wrong password and
    /// the like, and not for a mistake in what was asked.
    case error(isAuthentication: Bool, description: String)

    /// The response from its JSON, or nil for what isn't one.
    public init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let type = object["type"] as? String
        else { return nil }
        switch type {
        case "success":
            self = .success
        case "auth_message":
            guard let kind = (object["auth_message_type"] as? String).flatMap(Message.init) else { return nil }
            self = .authMessage(kind, object["auth_message"] as? String ?? "")
        case "error":
            self = .error(
                isAuthentication: object["error_type"] as? String == "auth_error",
                description: object["description"] as? String ?? ""
            )
        default:
            return nil
        }
    }
}

/// A connection to greetd. Its calls block, so they're made off the main
/// thread; one at a time, as greetd answers each before the next.
public final class GreetdClient: @unchecked Sendable {

    public enum Failure: Error, Equatable {
        /// There's no greetd to ask: `GREETD_SOCK` isn't set.
        case noSocket
        case notConnected(Int32)
        /// greetd closed the connection, or sent what isn't an answer.
        case badAnswer
    }

    /// The socket greetd gave this greeter, if greetd runs it.
    public static var socketPath: String? {
        let path = ProcessInfo.processInfo.environment["GREETD_SOCK"]
        return path?.isEmpty == false ? path : nil
    }

    private let descriptor: Int32

    private let lock = NSLock()

    /// Connects to greetd's socket.
    public init(path: String) throws {
        #if os(Linux)
        let stream = Int32(SOCK_STREAM.rawValue)
        #else
        let stream = SOCK_STREAM
        #endif
        // Kept apart from the property until it's connected: once every
        // property is set, a throw runs `deinit` too, which would close the
        // socket a second time, and by then the number may be another's.
        let descriptor = socket(AF_UNIX, stream, 0)
        guard descriptor >= 0 else {
            throw Failure.notConnected(errno)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            close(descriptor)
            throw Failure.notConnected(ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(descriptor)
            throw Failure.notConnected(code)
        }
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    /// Asks greetd, and waits for its answer, off the caller's thread.
    public func send(_ request: GreetdRequest) async throws -> GreetdResponse {
        try await Task.detached { [self] in
            try exchange(request)
        }.value
    }

    private func exchange(_ request: GreetdRequest) throws -> GreetdResponse {
        lock.lock()
        defer { lock.unlock() }
        try write(Self.frame(request.json))
        let header = try read(4)
        let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        // An answer is a few lines at most.
        guard length <= 1 << 20, let response = GreetdResponse(json: try read(Int(length))) else {
            throw Failure.badAnswer
        }
        return response
    }

    /// A message as it's sent: its length, then itself.
    public static func frame(_ json: Data) -> Data {
        var length = UInt32(json.count)
        return Data(bytes: &length, count: 4) + json
    }

    private func write(_ data: Data) throws {
        var sent = 0
        let bytes = [UInt8](data)
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { buffer in
                #if os(Linux)
                Glibc.send(descriptor, buffer.baseAddress, buffer.count, Int32(MSG_NOSIGNAL))
                #else
                Darwin.write(descriptor, buffer.baseAddress, buffer.count)
                #endif
            }
            guard count > 0 else {
                if count < 0, errno == EINTR { continue }
                throw Failure.badAnswer
            }
            sent += count
        }
    }

    private func read(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        var received = 0
        while received < count {
            let result = bytes[received...].withUnsafeMutableBytes { buffer in
                recv(descriptor, buffer.baseAddress, buffer.count, 0)
            }
            guard result > 0 else {
                if result < 0, errno == EINTR { continue }
                throw Failure.badAnswer
            }
            received += result
        }
        return Data(bytes)
    }
}
