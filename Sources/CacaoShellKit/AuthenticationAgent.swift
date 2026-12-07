//
//  AuthenticationAgent.swift
//  CacaoShellKit
//

import DBus
import Foundation

/// The session's polkit agent: what polkit asks when an app wants to do
/// something only an administrator may, such as `pkexec` running a program
/// as root. The menu bar runs one and asks for the password in a dialog.
///
/// The agent keeps no UI and checks no password: `events` says which
/// request to show, the UI runs an `AuthenticationHelper` for it, and calls
/// `finish` with how it went. polkit hears of a right password from the
/// helper itself, not from the agent.
public actor AuthenticationAgent {

    /// What the UI is told.
    public enum Event: Sendable {
        /// A request to ask the user about.
        case began(AuthenticationRequest)
        /// A request that's over, however it went: stop asking.
        case ended(cookie: String)
    }

    /// How a request went.
    public enum Outcome: Sendable {
        /// The helper took the password.
        case authenticated
        /// The user changed their mind, or polkit took the request back.
        case cancelled
        /// The password couldn't be asked for or checked at all.
        case failed
    }

    public let connection: DBusConnection

    public nonisolated let events: AsyncStream<Event>

    private let continuation: AsyncStream<Event>.Continuation

    /// The requests polkit waits to hear about, by their cookies.
    private var waiting: [String: CheckedContinuation<Outcome, Never>] = [:]

    /// - Parameter connection: One to the system bus, where polkit is.
    public init(connection: DBusConnection) {
        self.connection = connection
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
    }

    /// Serves the agent, and registers it with polkit for a login session.
    ///
    /// - Throws: polkit's error, such as that the session already has an
    ///   agent. Nothing is served then.
    public func start(sessionID: String, locale: String = AuthenticationAgent.locale) async throws {
        await connection.export(DBusExportedObject([implementation()]), at: ShellDBus.polkitAgentPath)
        do {
            try await connection.callMethod(
                destination: ShellDBus.polkitName,
                path: ShellDBus.polkitAuthorityPath,
                interface: ShellDBus.polkitAuthorityInterface,
                method: DBusMember(rawValue: "RegisterAuthenticationAgent")!,
                arguments: [
                    try Self.subject(sessionID: sessionID),
                    .string(locale),
                    .string(ShellDBus.polkitAgentPath.rawValue),
                ]
            )
        } catch {
            await connection.unexport(at: ShellDBus.polkitAgentPath)
            throw error
        }
    }

    // MARK: From the UI

    /// Says how a request went, which answers polkit's call. Does nothing
    /// for a request that's already over.
    public func finish(_ cookie: String, _ outcome: Outcome) {
        guard let request = waiting.removeValue(forKey: cookie) else { return }
        request.resume(returning: outcome)
        continuation.yield(.ended(cookie: cookie))
    }

    // MARK: From polkit

    /// `BeginAuthentication`: returns once the request is over, which is
    /// how polkit learns the agent is done with it.
    func begin(_ arguments: [DBusMessageArgument]) async throws {
        let request = try AuthenticationRequest(arguments: arguments)
        guard waiting[request.cookie] == nil else {
            throw DBusError(name: Self.failed, message: "Already asking about this request")
        }
        let outcome = await withCheckedContinuation { (reply: CheckedContinuation<Outcome, Never>) in
            waiting[request.cookie] = reply
            continuation.yield(.began(request))
        }
        switch outcome {
        case .authenticated:
            return
        case .cancelled:
            throw DBusError(name: Self.cancelled, message: "The authentication was cancelled")
        case .failed:
            throw DBusError(name: Self.failed, message: "The password couldn't be checked")
        }
    }

    /// `CancelAuthentication`: polkit takes a request back, as when the
    /// app that asked has gone.
    func cancel(_ arguments: [DBusMessageArgument]) {
        guard case let .string(cookie)? = arguments.first else { return }
        finish(cookie, .cancelled)
    }

    // MARK: The interface

    static let cancelled = DBusError.Name(rawValue: "org.freedesktop.PolicyKit1.Error.Cancelled")!

    static let failed = DBusError.Name(rawValue: "org.freedesktop.PolicyKit1.Error.Failed")!

    /// A login session as polkit's subject: `(sa{sv})`.
    static func subject(sessionID: String) throws -> DBusMessageArgument {
        let details = [
            DBusMessageArgument.Dictionary.Entry(
                key: .string("session-id"),
                value: .variant(DBusMessageArgument.Variant(.string(sessionID)))
            ),
        ]
        guard let dictionary = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, details),
              let structure = DBusMessageArgument.Structure([.string("unix-session"), .dictionary(dictionary)])
        else {
            throw DBusProtocolError.invalidValue("Could not build the session subject")
        }
        return .struct(structure)
    }

    private func implementation() -> DBusInterfaceImplementation {
        DBusInterfaceImplementation(
            name: ShellDBus.polkitAgentInterface,
            methods: [
                .init(
                    name: DBusMember(rawValue: "BeginAuthentication")!,
                    inputSignature: DBusSignature(rawValue: "sssa{ss}sa(sa{sv})")!,
                    inputNames: ["action_id", "message", "icon_name", "details", "cookie", "identities"]
                ) { [weak self] call in
                    guard let self else {
                        throw DBusError(name: Self.failed, message: "The agent has gone")
                    }
                    try await self.begin(call.arguments)
                    return []
                },
                .init(
                    name: DBusMember(rawValue: "CancelAuthentication")!,
                    inputSignature: DBusSignature(rawValue: "s")!,
                    inputNames: ["cookie"]
                ) { [weak self] call in
                    await self?.cancel(call.arguments)
                    return []
                },
            ]
        )
    }
}

// MARK: - The session

public extension AuthenticationAgent {

    /// The user's locale as polkit takes it, for the messages it sends.
    static var locale: String {
        let environment = ProcessInfo.processInfo.environment
        for name in ["LC_ALL", "LC_MESSAGES", "LANG"] {
            if let value = environment[name], !value.isEmpty {
                return value
            }
        }
        return "C"
    }

    /// The login session this process is in: what the session's environment
    /// says, and otherwise what logind does.
    ///
    /// - Parameter connection: One to the system bus.
    static func sessionID(on connection: DBusConnection) async -> String? {
        if let id = ProcessInfo.processInfo.environment["XDG_SESSION_ID"], !id.isEmpty {
            return id
        }
        guard let session = try? await connection.callMethod(
            destination: ShellDBus.loginName,
            path: ShellDBus.loginManagerPath,
            interface: ShellDBus.loginManagerInterface,
            method: DBusMember(rawValue: "GetSessionByPID")!,
            arguments: [.uint32(UInt32(ProcessInfo.processInfo.processIdentifier))]
        ), case let .objectPath(path)? = session.first else {
            return nil
        }
        let id = try? await connection.callMethod(
            destination: ShellDBus.loginName,
            path: path,
            interface: DBusWellKnown.propertiesInterface,
            method: DBusMember(rawValue: "Get")!,
            arguments: [.string(ShellDBus.loginSessionInterface.rawValue), .string("Id")]
        )
        return id?.first?.stringValue
    }
}
