//
//  GreetdTests.swift
//  CacaoShellKitTests
//
//  greetd's messages, a client against a stand-in for greetd on a socket
//  of the tests' own, and who and what the login screen offers.
//

import Foundation
import Testing
@testable import CacaoShellKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

@Suite struct GreetdMessageTests {

    private func object(_ request: GreetdRequest) -> NSDictionary? {
        try? JSONSerialization.jsonObject(with: request.json) as? NSDictionary
    }

    @Test func requestsAsJSON() {
        #expect(object(.createSession(username: "someone")) == ["type": "create_session", "username": "someone"])
        #expect(object(.postAuthMessageResponse("a \"secret\"\n")) == ["type": "post_auth_message_response", "response": "a \"secret\"\n"])
        #expect(object(.postAuthMessageResponse(nil)) == ["type": "post_auth_message_response"])
        #expect(object(.startSession(command: ["cacao-session", "--sway"], environment: ["A=b"])) == [
            "type": "start_session", "cmd": ["cacao-session", "--sway"], "env": ["A=b"],
        ])
        #expect(object(.cancelSession) == ["type": "cancel_session"])
    }

    @Test func responsesFromJSON() {
        func response(_ json: String) -> GreetdResponse? {
            GreetdResponse(json: Data(json.utf8))
        }
        #expect(response(#"{"type":"success"}"#) == .success)
        #expect(response(#"{"type":"auth_message","auth_message_type":"secret","auth_message":"Password: "}"#) == .authMessage(.secret, "Password: "))
        #expect(response(#"{"type":"auth_message","auth_message_type":"visible","auth_message":"Code:"}"#) == .authMessage(.visible, "Code:"))
        #expect(response(#"{"type":"auth_message","auth_message_type":"info","auth_message":"Touch the reader"}"#) == .authMessage(.info, "Touch the reader"))
        #expect(response(#"{"type":"error","error_type":"auth_error","description":"pam_authenticate: AUTH_ERR"}"#) == .error(isAuthentication: true, description: "pam_authenticate: AUTH_ERR"))
        #expect(response(#"{"type":"error","error_type":"error","description":"a session is already being configured"}"#) == .error(isAuthentication: false, description: "a session is already being configured"))
        #expect(response(#"{"type":"something_new"}"#) == nil)
        #expect(response(#"{"type":"auth_message","auth_message_type":"hologram"}"#) == nil)
        #expect(response("not json") == nil)
    }

    @Test func framesMessagesWithTheirLength() {
        let framed = GreetdClient.frame(Data("{}".utf8))
        #expect(framed.count == 6)
        #expect(framed.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } == 2)
        #expect(framed.suffix(2) == Data("{}".utf8))
    }
}

@Suite struct GreetdClientTests {

    /// A stand-in for greetd: a socket that takes one connection and
    /// answers each request with the next answer, keeping what was asked.
    private final class StandIn: @unchecked Sendable {

        let path: String

        private let listener: Int32

        private let lock = NSLock()

        private var received = [String]()

        var requests: [String] {
            lock.lock()
            defer { lock.unlock() }
            return received
        }

        init(answers: [String]) throws {
            path = "/tmp/cacao-greetd-\(UInt32.random(in: 0 ... .max)).sock"
            #if os(Linux)
            listener = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
            #else
            listener = socket(AF_UNIX, SOCK_STREAM, 0)
            #endif
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, listen(listener, 1) == 0 else {
                throw GreetdClient.Failure.notConnected(errno)
            }
            let listener = listener
            Thread.detachNewThread { [self] in
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { return }
                defer { close(connection) }
                func read(_ count: Int) -> [UInt8]? {
                    var bytes = [UInt8](repeating: 0, count: count)
                    var got = 0
                    while got < count {
                        let result = bytes[got...].withUnsafeMutableBytes { recv(connection, $0.baseAddress, $0.count, 0) }
                        guard result > 0 else { return nil }
                        got += result
                    }
                    return bytes
                }
                for answer in answers {
                    guard let header = read(4) else { return }
                    let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                    guard let body = read(Int(length)) else { return }
                    lock.lock()
                    received.append(String(decoding: body, as: UTF8.self))
                    lock.unlock()
                    let framed = [UInt8](GreetdClient.frame(Data(answer.utf8)))
                    _ = framed.withUnsafeBytes { send(connection, $0.baseAddress, $0.count, 0) }
                }
            }
        }

        deinit {
            close(listener)
            unlink(path)
        }
    }

    @Test func logsInAndStartsTheSession() async throws {
        let greetd = try StandIn(answers: [
            #"{"type":"auth_message","auth_message_type":"secret","auth_message":"Password: "}"#,
            #"{"type":"success"}"#,
            #"{"type":"success"}"#,
        ])
        let client = try GreetdClient(path: greetd.path)
        #expect(try await client.send(.createSession(username: "someone")) == .authMessage(.secret, "Password: "))
        #expect(try await client.send(.postAuthMessageResponse("secret")) == .success)
        #expect(try await client.send(.startSession(command: ["cacao-session"], environment: [])) == .success)
        #expect(greetd.requests == [
            #"{"type":"create_session","username":"someone"}"#,
            #"{"response":"secret","type":"post_auth_message_response"}"#,
            #"{"cmd":["cacao-session"],"env":[],"type":"start_session"}"#,
        ])
    }

    @Test func greetdThatGoesAwayFails() async throws {
        let greetd = try StandIn(answers: ["nonsense"])
        let client = try GreetdClient(path: greetd.path)
        await #expect(throws: GreetdClient.Failure.badAnswer) {
            try await client.send(.cancelSession)
        }
        // And it has hung up.
        await #expect(throws: GreetdClient.Failure.badAnswer) {
            try await client.send(.cancelSession)
        }
    }

    @Test func noGreetdToConnectTo() {
        #expect(throws: GreetdClient.Failure.self) {
            _ = try GreetdClient(path: "/tmp/cacao-greetd-nobody.sock")
        }
    }
}

@Suite struct LoginChoicesTests {

    @Test func peopleInThePasswordFile() {
        let passwd = """
            root:x:0:0:root:/root:/bin/bash
            daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin
            second:x:1001:1001::/home/second:/bin/zsh
            first:x:1000:1000:First Person,,,:/home/first:/bin/bash
            service:x:1002:1002:A Service:/var/lib/service:/usr/sbin/nologin
            other:x:1003:1003:Other:/home/other:/bin/false
            nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin
            broken line
            """
        #expect(LoginUser.users(passwd: passwd) == [
            LoginUser(name: "first", fullName: "First Person"),
            LoginUser(name: "second", fullName: "second"),
        ])
        #expect(LoginUser.users(passwd: "").isEmpty)
    }

    @Test func sessionsFromTheirEntries() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cacao-sessions-\(UInt32.random(in: 0 ... .max))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func write(_ name: String, _ contents: String) throws {
            try contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try write("cacao.desktop", "[Desktop Entry]\nType=Application\nName=Cacao\nExec=cacao-session\n")
        try write("cacao-sway.desktop", "[Desktop Entry]\nType=Application\nName=Cacao (sway)\nExec=cacao-session --sway\n")
        try write("hidden.desktop", "[Desktop Entry]\nType=Application\nName=Hidden\nExec=hidden\nNoDisplay=true\n")
        try write("nothing.desktop", "[Desktop Entry]\nType=Application\nName=Nothing\n")
        let sessions = LoginSession.installed(in: [directory])
        #expect(sessions == [
            LoginSession(id: "cacao", name: "Cacao", command: ["cacao-session"]),
            LoginSession(id: "cacao-sway", name: "Cacao (sway)", command: ["cacao-session", "--sway"]),
        ])
        #expect(LoginSession.preferred(among: sessions, last: "cacao-sway")?.id == "cacao-sway")
        #expect(LoginSession.preferred(among: sessions, last: "gone")?.id == "cacao")
        #expect(LoginSession.preferred(among: sessions, last: nil)?.id == "cacao")
        #expect(LoginSession.preferred(among: [sessions[1]], last: nil)?.id == "cacao-sway")
        #expect(LoginSession.preferred(among: [], last: nil) == nil)
    }
}
