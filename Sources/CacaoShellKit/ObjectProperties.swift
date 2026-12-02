//
//  ObjectProperties.swift
//  CacaoShellKit
//

import DBus

/// Follows the properties of one interface of one object: reads them all,
/// then keeps them current from the object's `PropertiesChanged` signals.
///
/// The properties are `nil` while the service doesn't answer, and are read
/// again when it comes back, so a view of a system service outlives the
/// service's restarts.
public actor ObjectProperties {

    public typealias Properties = [String: DBusMessageArgument]

    public let connection: DBusConnection

    public let service: DBusBusName

    public let path: DBusObjectPath

    public let interface: DBusInterface

    /// The properties as last known, or `nil` while the service doesn't
    /// answer.
    public private(set) var properties: Properties?

    private var continuation: AsyncStream<Properties?>.Continuation?

    private var following: [Task<Void, Never>] = []

    /// Whether the properties are being read, and whether something changed
    /// meanwhile, so they're read once more.
    private var isReading = false

    private var readAgain = false

    /// Whether the stream has had its first value.
    private var didYield = false

    public init(connection: DBusConnection, service: DBusBusName, path: DBusObjectPath, interface: DBusInterface) {
        self.connection = connection
        self.service = service
        self.path = path
        self.interface = interface
    }

    /// Starts following the properties.
    ///
    /// - Returns: The properties after each change, starting with the
    ///   current ones.
    public func start() async throws -> AsyncStream<Properties?> {
        let changes = try await connection.signals(matching: .propertiesChanged(interface: interface, path: path))
        let owners = try await connection.signals(
            interface: DBusWellKnown.busInterface,
            member: DBusMember(rawValue: "NameOwnerChanged")!,
            sender: DBusWellKnown.busName
        )
        let (stream, continuation) = AsyncStream.makeStream(of: Properties?.self)
        self.continuation = continuation
        let service = service.rawValue
        following = [
            Task { [weak self] in
                for await message in changes {
                    await self?.changed(message)
                }
            },
            Task { [weak self] in
                for await message in owners {
                    guard message.arguments.count == 3,
                          case let .string(name) = message.arguments[0],
                          name == service,
                          case let .string(newOwner) = message.arguments[2]
                    else { continue }
                    await self?.ownerChanged(hasOwner: !newOwner.isEmpty)
                }
            },
        ]
        await read()
        return stream
    }

    public func stop() {
        following.forEach { $0.cancel() }
        following = []
        continuation?.finish()
        continuation = nil
    }

    /// The properties a `PropertiesChanged` signal carries, and whether it
    /// names some without their values.
    static func changes(in message: DBusMessage) -> (changed: Properties, hasInvalidated: Bool)? {
        guard message.arguments.count == 3,
              case let .dictionary(dictionary) = message.arguments[1],
              case let .array(invalidated) = message.arguments[2]
        else { return nil }
        var changed = Properties()
        for entry in dictionary {
            guard let key = entry.key.stringValue else { continue }
            if case let .variant(variant) = entry.value {
                changed[key] = variant.element
            } else {
                changed[key] = entry.value
            }
        }
        return (changed, !invalidated.isEmpty)
    }

    private func changed(_ message: DBusMessage) async {
        guard let (changed, hasInvalidated) = Self.changes(in: message) else { return }
        // Being read, or not read yet: the reply may be older than this
        // change, so it's read once more.
        guard !isReading, var properties, !hasInvalidated else {
            await read()
            return
        }
        properties.merge(changed) { _, new in new }
        set(properties)
    }

    private func ownerChanged(hasOwner: Bool) async {
        if hasOwner {
            await read()
        } else if !isReading {
            set(nil)
        } else {
            readAgain = true
        }
    }

    private func read() async {
        guard !isReading else {
            readAgain = true
            return
        }
        isReading = true
        var properties: Properties?
        repeat {
            readAgain = false
            properties = try? await connection.getAllProperties(destination: service, path: path, interface: interface)
        } while readAgain
        isReading = false
        set(properties)
    }

    private func set(_ properties: Properties?) {
        guard properties != self.properties || !didYield else { return }
        self.properties = properties
        didYield = true
        continuation?.yield(properties)
    }
}
