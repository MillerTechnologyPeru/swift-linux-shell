//
//  LoginChoices.swift
//  CacaoShellKit
//

import Foundation

/// Someone who can log in at the login screen.
public struct LoginUser: Identifiable, Equatable, Sendable {

    /// The login name.
    public var name: String

    /// The name in full, or the login name where there's none.
    public var fullName: String

    public var id: String { name }

    public init(name: String, fullName: String) {
        self.name = name
        self.fullName = fullName
    }

    /// The people in a password file: those with a user ID a person has,
    /// from 1000 up to the IDs systems keep for nobody, and a shell to log
    /// in to. Ordered by ID, so the first is who set the computer up.
    public static func users(passwd: String) -> [LoginUser] {
        var users: [(id: Int, user: LoginUser)] = []
        for line in passwd.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 7, !fields[0].isEmpty, !fields[0].hasPrefix("#"),
                  let id = Int(fields[2]), (1000..<60000).contains(id)
            else { continue }
            let shell = fields[6]
            guard !shell.hasSuffix("/nologin"), !shell.hasSuffix("/false") else { continue }
            // The GECOS field: the name, then a comma before the rest.
            let full = fields[4].split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let name = full.trimmingCharacters(in: .whitespaces)
            users.append((id, LoginUser(name: fields[0], fullName: name.isEmpty ? fields[0] : name)))
        }
        return users.sorted { $0.id < $1.id }.map(\.user)
    }

    /// The people who can log in to this computer.
    public static var installed: [LoginUser] {
        users(passwd: (try? String(contentsOfFile: "/etc/passwd", encoding: .utf8)) ?? "")
    }
}

/// A session to log in to: a desktop, from its entry among the system's
/// Wayland sessions.
public struct LoginSession: Identifiable, Equatable, Sendable {

    /// The entry's file name, less `.desktop`.
    public var id: String

    public var name: String

    /// What to run.
    public var command: [String]

    public init(id: String, name: String, command: [String]) {
        self.id = id
        self.name = name
        self.command = command
    }

    /// Where systems keep their Wayland sessions' entries.
    public static let directories = [
        URL(fileURLWithPath: "/usr/local/share/wayland-sessions", isDirectory: true),
        URL(fileURLWithPath: "/usr/share/wayland-sessions", isDirectory: true),
    ]

    /// The sessions with entries in some folders, by name; an entry with
    /// nothing to run isn't one.
    public static func installed(in directories: [URL] = directories) -> [LoginSession] {
        DesktopEntry.installed(in: directories).compactMap { entry in
            guard !entry.noDisplay, let command = entry.commandLine else { return nil }
            return LoginSession(id: entry.id, name: entry.name, command: command)
        }
    }

    /// The session to offer first: the one last chosen if it's still
    /// there, then Cacao's own, then the first.
    public static func preferred(among sessions: [LoginSession], last: String?) -> LoginSession? {
        sessions.first { $0.id == last } ?? sessions.first { $0.id == "cacao" } ?? sessions.first
    }
}
