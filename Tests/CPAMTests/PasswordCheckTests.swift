//
//  PasswordCheckTests.swift
//  CPAMTests
//
//  The password check against PAM services of the tests' own, which let
//  anyone in or no one, so no real password is needed.
//

#if os(Linux)
import CPAM
import Foundation
import Testing

@Suite struct PasswordCheckTests {

    /// A directory of PAM services: `permit` lets anyone in, and `deny`
    /// no one.
    private func services() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cpam-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "auth required pam_permit.so\n".write(to: directory.appendingPathComponent("permit"), atomically: true, encoding: .utf8)
        try "auth required pam_deny.so\n".write(to: directory.appendingPathComponent("deny"), atomically: true, encoding: .utf8)
        return directory
    }

    @Test func aServiceThatLetsAnyoneInSaysYes() throws {
        let directory = try services()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(cpam_check_password("permit", directory.path, nil, "anything") == 0)
    }

    @Test func aServiceThatLetsNoOneInSaysNo() throws {
        let directory = try services()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = cpam_check_password("deny", directory.path, nil, "anything")
        #expect(result != 0)
        #expect(!String(cString: cpam_error_message(result)).isEmpty)
    }

    @Test func aServiceThatIsNotThereSaysNo() throws {
        let directory = try services()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(cpam_check_password("missing", directory.path, nil, "anything") != 0)
    }
}
#endif
