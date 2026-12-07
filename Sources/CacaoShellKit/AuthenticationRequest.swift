//
//  AuthenticationRequest.swift
//  CacaoShellKit
//

import DBus

/// What polkit asks the session's agent: to have one of some users prove
/// who they are, so an app may do something.
public struct AuthenticationRequest: Identifiable, Equatable, Sendable {

    /// Who may authenticate.
    public enum Identity: Equatable, Sendable {
        /// A user, by ID.
        case user(UInt32)
        /// Anyone in a group, by its ID.
        case group(UInt32)
    }

    /// The action asked for, such as `org.freedesktop.policykit.exec`.
    public var actionID: String

    /// What to tell the user, in their language.
    public var message: String

    /// An icon name, or empty.
    public var iconName: String

    /// More about the action, such as the program to run.
    public var details: [String: String]

    /// What names this request to polkit and to its helper.
    public var cookie: String

    public var identities: [Identity]

    public var id: String { cookie }

    public init(
        actionID: String,
        message: String,
        iconName: String = "",
        details: [String: String] = [:],
        cookie: String,
        identities: [Identity]
    ) {
        self.actionID = actionID
        self.message = message
        self.iconName = iconName
        self.details = details
        self.cookie = cookie
        self.identities = identities
    }

    /// The request from `BeginAuthentication`'s arguments: `sssa{ss}sa(sa{sv})`.
    public init(arguments: [DBusMessageArgument]) throws {
        guard arguments.count == 6,
              case let .string(actionID) = arguments[0],
              case let .string(message) = arguments[1],
              case let .string(iconName) = arguments[2],
              case let .dictionary(details) = arguments[3],
              case let .string(cookie) = arguments[4],
              case let .array(identities) = arguments[5]
        else {
            throw DBusError(name: .invalidArguments, message: "BeginAuthentication takes sssa{ss}sa(sa{sv})")
        }
        self.actionID = actionID
        self.message = message
        self.iconName = iconName
        self.cookie = cookie
        self.details = [:]
        for entry in details {
            if let key = entry.key.stringValue, let value = entry.value.stringValue {
                self.details[key] = value
            }
        }
        self.identities = identities.compactMap(Identity.init)
    }

    /// The user to ask for a password: the one given if they're among
    /// those who may authenticate, and otherwise the first who may, which
    /// is the administrator where the user isn't one.
    public func user(preferring user: UInt32) -> UInt32? {
        var first: UInt32?
        for identity in identities {
            guard case let .user(id) = identity else { continue }
            if id == user {
                return id
            }
            first = first ?? id
        }
        return first
    }
}

extension AuthenticationRequest.Identity {

    /// An identity as polkit sends it: its kind, then `uid` or `gid`.
    init?(_ argument: DBusMessageArgument) {
        guard case let .struct(structure) = argument, structure.count == 2,
              case let .string(kind) = structure[0],
              case let .dictionary(details) = structure[1]
        else { return nil }
        func number(_ name: String) -> UInt32? {
            for entry in details where entry.key.stringValue == name {
                var value = entry.value
                if case let .variant(variant) = value {
                    value = variant.element
                }
                if case let .uint32(number) = value {
                    return number
                }
            }
            return nil
        }
        switch kind {
        case "unix-user":
            guard let id = number("uid") else { return nil }
            self = .user(id)
        case "unix-group":
            guard let id = number("gid") else { return nil }
            self = .group(id)
        default:
            return nil
        }
    }
}
