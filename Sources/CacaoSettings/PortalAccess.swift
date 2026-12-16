//
//  PortalAccess.swift
//  CacaoSettings
//

import CacaoShellKit
import DBus
import Foundation

/// The portal backend's access dialog, `org.freedesktop.impl.portal.Access`:
/// how xdg-desktop-portal asks the user whether an app may do something,
/// such as take a screenshot without the toolbar. xdg-desktop-portal offers
/// apps the screenshot portal only where the backend can ask.
///
/// It asks in a notification, with the app's words and buttons to allow or
/// deny. An answer not given in time, or a notification closed, denies.
enum PortalAccess {

    static let interface = DBusInterface(rawValue: "org.freedesktop.impl.portal.Access")!

    /// How long the question waits for an answer.
    static let timeout: Duration = .seconds(60)

    static func implementation(on connection: DBusConnection) -> DBusInterfaceImplementation {
        DBusInterfaceImplementation(
            name: interface,
            methods: [
                .init(
                    name: DBusMember(rawValue: "AccessDialog")!,
                    inputSignature: DBusSignature(rawValue: "osssssa{sv}")!,
                    outputSignature: DBusSignature(rawValue: "ua{sv}")!,
                    inputNames: ["handle", "app_id", "parent_window", "title", "subtitle", "body", "options"],
                    outputNames: ["response", "results"]
                ) { call in
                    let question = Question(call.arguments)
                    let isGranted = await ask(question, on: connection)
                    guard let results = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, []) else {
                        throw DBusError(name: .failed, message: "The results couldn't be made")
                    }
                    let response: PortalScreenshot.Response = isGranted ? .success : .cancelled
                    return [.uint32(response.rawValue), .dictionary(results)]
                },
            ]
        )
    }

    /// What an app's request asks.
    struct Question: Equatable {

        var appID = ""

        var title = ""

        var subtitle = ""

        var body = ""

        var grantLabel = "Allow"

        var denyLabel = "Deny"

        init(appID: String = "", title: String = "", subtitle: String = "", body: String = "") {
            self.appID = appID
            self.title = title
            self.subtitle = subtitle
            self.body = body
        }

        init(_ arguments: [DBusMessageArgument]) {
            func string(_ index: Int) -> String {
                guard arguments.indices.contains(index), case let .string(text) = arguments[index] else { return "" }
                return text
            }
            self.init(appID: string(1), title: string(3), subtitle: string(4), body: string(5))
            guard arguments.count == 7, case let .dictionary(entries) = arguments[6] else { return }
            for entry in entries {
                var value = entry.value
                if case let .variant(variant) = value {
                    value = variant.element
                }
                guard case let .string(label) = value, !label.isEmpty else { continue }
                switch entry.key.stringValue {
                case "grant_label": grantLabel = label
                case "deny_label": denyLabel = label
                default: break
                }
            }
        }

        /// The notification's text: the subtitle, then the body.
        var text: String {
            [subtitle, body].filter { !$0.isEmpty }.joined(separator: "\n")
        }

        /// The notification's title: the app's, or a general one.
        var summary: String {
            title.isEmpty ? "Allow \(appID.isEmpty ? "an app" : appID)?" : title
        }
    }

    static let notifications = (
        name: DBusBusName(rawValue: "org.freedesktop.Notifications")!,
        path: DBusObjectPath(rawValue: "/org/freedesktop/Notifications")!,
        interface: DBusInterface(rawValue: "org.freedesktop.Notifications")!
    )

    /// Asks in a notification. Whether the user allowed it.
    static func ask(_ question: Question, on connection: DBusConnection) async -> Bool {
        let names = notifications
        guard let signals = try? await connection.signals(
                  matching: DBusMatchRule(type: .signal, interface: names.interface, path: names.path)),
              let actions = DBusMessageArgument.Array(type: .string, [
                  .string("grant"), .string(question.grantLabel),
                  .string("deny"), .string(question.denyLabel),
              ]),
              let hints = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, [
                  .init(key: .string("urgency"), value: .variant(.init(.byte(2)))),
              ]),
              let reply = try? await connection.callMethod(
                  destination: names.name, path: names.path, interface: names.interface,
                  method: DBusMember(rawValue: "Notify")!,
                  arguments: [
                      .string("Privacy"), .uint32(0), .string("dialog-question"),
                      .string(question.summary), .string(question.text),
                      .array(actions), .dictionary(hints), .int32(0),
                  ]),
              case let .uint32(id)? = reply.first
        else {
            log("Could not ask about \(question.appID): no notifications")
            return false
        }
        let answer = Task { () -> Bool in
            for await signal in signals {
                guard case let .uint32(which)? = signal.arguments.first, which == id else { continue }
                if signal.member?.rawValue == "ActionInvoked" {
                    guard signal.arguments.count > 1, case let .string(action) = signal.arguments[1] else { return false }
                    return action == "grant"
                }
                return false
            }
            return false
        }
        let timeout = Task {
            try? await Task.sleep(for: timeout)
            answer.cancel()
            // The question goes with the time to answer it.
            _ = try? await connection.callMethod(
                destination: names.name, path: names.path, interface: names.interface,
                method: DBusMember(rawValue: "CloseNotification")!,
                arguments: [.uint32(id)])
        }
        let isGranted = await answer.value
        timeout.cancel()
        return isGranted
    }
}
