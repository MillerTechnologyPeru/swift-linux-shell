//
//  AuthenticationTests.swift
//  CacaoShellKitTests
//
//  The polkit agent on a private bus, with a stand-in for polkit on another
//  connection, and the helper's lines.
//

import DBus
import Foundation
import ShellTestSupport
import Testing
@testable import CacaoShellKit

@Suite struct AuthenticationHelperTests {

    @Test func readsTheHelpersLines() {
        #expect(AuthenticationHelper.event(line: "PAM_PROMPT_ECHO_OFF Password: ") == .prompt("Password: ", isSecret: true))
        #expect(AuthenticationHelper.event(line: "PAM_PROMPT_ECHO_ON login:") == .prompt("login:", isSecret: false))
        #expect(AuthenticationHelper.event(line: "PAM_TEXT_INFO Place your finger on the reader") == .info("Place your finger on the reader"))
        #expect(AuthenticationHelper.event(line: "PAM_ERROR_MSG Too many tries") == .error("Too many tries"))
        #expect(AuthenticationHelper.event(line: "SUCCESS") == .success)
        #expect(AuthenticationHelper.event(line: "FAILURE") == .failure)
        #expect(AuthenticationHelper.event(line: "Something else") == nil)
        #expect(AuthenticationHelper.event(line: "") == nil)
    }

    @Test func undoesTheHelpersEscapes() {
        #expect(AuthenticationHelper.unescape(#"Password: "#) == "Password: ")
        #expect(AuthenticationHelper.unescape(#"a\\b \"c\" d\ne\tf"#) == "a\\b \"c\" d\ne\tf")
        // Mot de passe, with the bytes of é in octal.
        #expect(AuthenticationHelper.unescape(#"Mot de passe pour Ren\303\251 :"#) == "Mot de passe pour René :")
        #expect(AuthenticationHelper.unescape(#"ends with \"#) == "ends with \\")
    }

    @Test func escapesAnswers() {
        #expect(AuthenticationHelper.escape("secret") == "secret")
        #expect(AuthenticationHelper.escape(#"back\slash"#) == #"back\\slash"#)
        #expect(AuthenticationHelper.escape("two\nlines") == #"two\nlines"#)
        #expect(AuthenticationHelper.escape("\"quoted\" é") == "\"quoted\" é")
    }

    @Test func promptsBecomeLabels() {
        #expect(AuthenticationHelper.label(prompt: "Password: ") == "Password")
        #expect(AuthenticationHelper.label(prompt: "Mot de passe :") == "Mot de passe")
        #expect(AuthenticationHelper.label(prompt: "Verification code") == "Verification code")
    }

    /// A stand-in for polkit's helper: it takes the cookie, asks for a
    /// password, and takes one.
    private func standIn() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cacao-helper-\(UInt32.random(in: 0 ... .max)).sh")
        let script = """
            #!/bin/sh
            read cookie
            [ "$1" = someone ] && [ "$cookie" = the-cookie ] || { echo FAILURE; exit 1; }
            echo "PAM_PROMPT_ECHO_OFF Password: "
            # Without -r, read undoes the doubled backslash, as the helper does.
            read answer
            if [ "$answer" = 'right\\one' ]; then echo SUCCESS; else echo FAILURE; fi
            """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// Starts a helper, trying again while the kernel calls its file busy.
    ///
    /// Linux refuses to run a file that is open for writing anywhere, and a
    /// process another test starts while the stand-in is being written holds
    /// it open until that process runs its own program.
    private func start(_ url: URL, cookie: String) async throws -> AuthenticationHelper {
        var attempt = 0
        while true {
            do {
                return try AuthenticationHelper(user: "someone", cookie: cookie, path: url.path)
            } catch {
                attempt += 1
                guard attempt < 50, "\(error)".contains("Text file busy") else { throw error }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    /// Everything a helper says, answering its prompt.
    private func run(_ url: URL, cookie: String = "the-cookie", answer: String) async throws -> [AuthenticationHelper.Event] {
        let helper = try await start(url, cookie: cookie)
        var events = [AuthenticationHelper.Event]()
        for await event in helper.events {
            events.append(event)
            if case .prompt = event {
                helper.answer(answer)
            }
        }
        return events
    }

    @Test func helperTakesTheRightPassword() async throws {
        let url = try standIn()
        defer { try? FileManager.default.removeItem(at: url) }
        // The helper undoes the doubled backslash.
        #expect(try await run(url, answer: #"right\one"#) == [.prompt("Password: ", isSecret: true), .success])
    }

    @Test func helperRefusesAWrongPassword() async throws {
        let url = try standIn()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await run(url, answer: "wrong") == [.prompt("Password: ", isSecret: true), .failure])
    }

    @Test func helperThatSaysNothingFails() async throws {
        // macOS keeps it in /usr/bin.
        let path = FileManager.default.isExecutableFile(atPath: "/bin/true") ? "/bin/true" : "/usr/bin/true"
        #expect(try await run(URL(fileURLWithPath: path), answer: "") == [.failure])
    }

    @Test func helperThatRefusesTheCookieFails() async throws {
        let url = try standIn()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await run(url, cookie: "another", answer: "") == [.failure])
    }
}

@Suite struct AuthenticationRequestTests {

    @Test func picksWhoToAsk() {
        var request = AuthenticationRequest(
            actionID: "org.freedesktop.policykit.exec",
            message: "Authentication is needed",
            cookie: "1-abc",
            identities: [.user(0), .group(27), .user(1000)]
        )
        #expect(request.user(preferring: 1000) == 1000)
        #expect(request.user(preferring: 1001) == 0)
        request.identities = [.group(27)]
        #expect(request.user(preferring: 1000) == nil)
    }
}

@Suite(.enabled(if: PrivateBus.isAvailable, "Needs dbus-daemon"), .serialized)
struct AuthenticationAgentTests {

    /// What the stand-in for polkit was told.
    private actor Registrations {

        var subjects = [DBusMessageArgument]()

        var paths = [String]()

        func add(_ arguments: [DBusMessageArgument]) {
            guard arguments.count == 3 else { return }
            subjects.append(arguments[0])
            paths.append(arguments[2].stringValue ?? "")
        }
    }

    /// A stand-in for polkit that takes registrations, or refuses them.
    private func authority(on connection: DBusConnection, refuses: Bool = false) async throws -> Registrations {
        let registrations = Registrations()
        let implementation = DBusInterfaceImplementation(
            name: ShellDBus.polkitAuthorityInterface,
            methods: [
                .init(
                    name: DBusMember(rawValue: "RegisterAuthenticationAgent")!,
                    inputSignature: DBusSignature(rawValue: "(sa{sv})ss")!,
                    inputNames: ["subject", "locale", "object_path"]
                ) { call in
                    if refuses {
                        throw DBusError(name: AuthenticationAgent.failed, message: "An agent already exists")
                    }
                    await registrations.add(call.arguments)
                    return []
                },
            ]
        )
        await connection.export(DBusExportedObject([implementation]), at: ShellDBus.polkitAuthorityPath)
        _ = try await connection.requestName(ShellDBus.polkitName)
        return registrations
    }

    /// `BeginAuthentication`, as polkit calls it. Returns the error's
    /// name, or nil when the call returns.
    private func begin(_ polkit: DBusConnection, agent: DBusBusName, cookie: String) async -> String? {
        let identity = DBusMessageArgument.struct(DBusMessageArgument.Structure([
            .string("unix-user"),
            .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [
                .init(key: .string("uid"), value: .variant(.init(.uint32(1000)))),
            ])!),
        ])!)
        do {
            try await polkit.callMethod(
                destination: agent,
                path: ShellDBus.polkitAgentPath,
                interface: ShellDBus.polkitAgentInterface,
                method: DBusMember(rawValue: "BeginAuthentication")!,
                arguments: [
                    .string("org.freedesktop.policykit.exec"),
                    .string("Authentication is needed to run a program"),
                    .string(""),
                    .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .string, [
                        .init(key: .string("program"), value: .string("/usr/bin/true")),
                    ])!),
                    .string(cookie),
                    .array(DBusMessageArgument.Array(type: identity.type, [identity])!),
                ]
            )
            return nil
        } catch let error as DBusError {
            return error.name.rawValue
        } catch {
            return "\(error)"
        }
    }

    /// The next event, or nil after a while.
    private func next(_ events: AsyncStream<AuthenticationAgent.Event>) async -> AuthenticationAgent.Event? {
        let waiter = Task {
            for await event in events {
                return Optional(event)
            }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waiter.cancel()
        }
        let event = await waiter.value
        timeout.cancel()
        return event
    }

    @Test func registersAndAnswersRequests() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let polkit = try await DBusConnection.connect(to: bus.address)
        let registrations = try await authority(on: polkit)
        let shell = try await DBusConnection.connect(to: bus.address)
        let agent = AuthenticationAgent(connection: shell)
        try await agent.start(sessionID: "7", locale: "en_US.UTF-8")

        #expect(await registrations.paths == [ShellDBus.polkitAgentPath.rawValue])
        #expect(await registrations.subjects == [try AuthenticationAgent.subject(sessionID: "7")])
        let name = try #require(await shell.uniqueName)

        // A request the user answers.
        let first = Task { await begin(polkit, agent: name, cookie: "1-first") }
        guard case let .began(request)? = await next(agent.events) else {
            Issue.record("No request began")
            return
        }
        #expect(request.actionID == "org.freedesktop.policykit.exec")
        #expect(request.message == "Authentication is needed to run a program")
        #expect(request.details == ["program": "/usr/bin/true"])
        #expect(request.cookie == "1-first")
        #expect(request.identities == [.user(1000)])
        await agent.finish("1-first", .authenticated)
        #expect(await first.value == nil)
        guard case .ended(cookie: "1-first")? = await next(agent.events) else {
            Issue.record("The request didn't end")
            return
        }

        // One the user cancels.
        let second = Task { await begin(polkit, agent: name, cookie: "2-second") }
        guard case .began? = await next(agent.events) else {
            Issue.record("No second request began")
            return
        }
        await agent.finish("2-second", .cancelled)
        #expect(await second.value == "org.freedesktop.PolicyKit1.Error.Cancelled")
        _ = await next(agent.events)

        // And one polkit takes back.
        let third = Task { await begin(polkit, agent: name, cookie: "3-third") }
        guard case .began? = await next(agent.events) else {
            Issue.record("No third request began")
            return
        }
        try await polkit.callMethod(
            destination: name,
            path: ShellDBus.polkitAgentPath,
            interface: ShellDBus.polkitAgentInterface,
            method: DBusMember(rawValue: "CancelAuthentication")!,
            arguments: [.string("3-third")]
        )
        #expect(await third.value == "org.freedesktop.PolicyKit1.Error.Cancelled")
        guard case .ended(cookie: "3-third")? = await next(agent.events) else {
            Issue.record("The request polkit took back didn't end")
            return
        }
        // Finishing it again does nothing.
        await agent.finish("3-third", .authenticated)

        await shell.close()
        await polkit.close()
    }

    @Test func servesNothingWhenRefused() async throws {
        let bus = try await PrivateBus.start()
        defer { bus.stop() }
        let polkit = try await DBusConnection.connect(to: bus.address)
        _ = try await authority(on: polkit, refuses: true)
        let shell = try await DBusConnection.connect(to: bus.address)
        let agent = AuthenticationAgent(connection: shell)
        await #expect(throws: DBusError.self) {
            try await agent.start(sessionID: "7")
        }
        let name = try #require(await shell.uniqueName)
        #expect(await begin(polkit, agent: name, cookie: "1-first") == "org.freedesktop.DBus.Error.UnknownObject")
        await shell.close()
        await polkit.close()
    }
}
