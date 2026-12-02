//
//  FakeObject.swift
//  ShellTestSupport
//

import DBus

/// An object on a test bus whose properties the tests set, standing in for
/// one of a system service's, such as UPower's display device.
public final class FakeObject: Sendable {

    private actor Values {

        var values: [String: DBusMessageArgument]

        init(_ values: [String: DBusMessageArgument]) {
            self.values = values
        }

        func value(_ name: String) -> DBusMessageArgument? {
            values[name]
        }

        func merge(_ changes: [String: DBusMessageArgument]) {
            values.merge(changes) { _, new in new }
        }
    }

    public let connection: DBusConnection

    public let path: DBusObjectPath

    public let interface: DBusInterface

    private let values: Values

    /// Serves the properties at a path of a connection.
    public init(
        on connection: DBusConnection,
        path: DBusObjectPath,
        interface: DBusInterface,
        properties: [String: DBusMessageArgument]
    ) async {
        self.connection = connection
        self.path = path
        self.interface = interface
        let values = Values(properties)
        self.values = values
        let implementation = DBusInterfaceImplementation(
            name: interface,
            properties: properties.map { name, value in
                .init(name: name, type: value.type) {
                    await values.value(name) ?? value
                }
            }
        )
        await connection.export(DBusExportedObject([implementation]), at: path)
    }

    /// Changes properties and says so, as a service does.
    public func set(_ changes: [String: DBusMessageArgument]) async throws {
        await values.merge(changes)
        try await connection.emitPropertiesChanged(at: path, interface: interface, changed: changes)
    }
}
