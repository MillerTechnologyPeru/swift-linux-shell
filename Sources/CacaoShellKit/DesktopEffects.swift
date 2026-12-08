//
//  DesktopEffects.swift
//  CacaoShellKit
//

import DBus
import Foundation

/// The desktop's effects setting, for the shell's own programs: the dock
/// and the menu bar are seen through while it's on.
public enum DesktopEffects {

    /// Follows the setting, from the settings portal: as it is, then again
    /// each time it changes. The stream ends when the connection to the
    /// session bus does.
    public static func follow() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let task = Task {
                guard let connection = try? await DBusConnection.connect(to: .session) else {
                    continuation.finish()
                    return
                }
                // Heard from before the first read, so no change is missed.
                let changes = try? await connection.signals(
                    interface: ShellDBus.portalSettingsInterface,
                    member: DBusMember(rawValue: "SettingChanged")!,
                    path: ShellDBus.portalPath
                )
                for method in ["ReadOne", "Read"] {
                    if let reply = try? await connection.callMethod(
                        destination: ShellDBus.portalName,
                        path: ShellDBus.portalPath,
                        interface: ShellDBus.portalSettingsInterface,
                        method: DBusMember(rawValue: method)!,
                        arguments: [.string(AppearanceSettings.cacaoNamespace), .string(key)]
                    ), case let .bool(isOn)? = reply.first.flatMap(PortalValue.init) {
                        continuation.yield(isOn)
                        break
                    }
                }
                if let changes {
                    for await message in changes {
                        guard message.arguments.count == 3,
                              case .string(AppearanceSettings.cacaoNamespace) = message.arguments[0],
                              case .string(key) = message.arguments[1],
                              case let .bool(isOn)? = PortalValue(message.arguments[2]) else { continue }
                        continuation.yield(isOn)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static let key = "effects"
}
