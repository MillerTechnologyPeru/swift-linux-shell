//
//  PortalValue+DBus.swift
//  CacaoShellKit
//

import DBus

public extension PortalValue {

    /// The value as a D-Bus message argument, not wrapped in a variant.
    var messageArgument: DBusMessageArgument {
        switch self {
        case let .uint32(value):
            return .uint32(value)
        case let .int32(value):
            return .int32(value)
        case let .string(value):
            return .string(value)
        case let .bool(value):
            return .boolean(value)
        case let .double(value):
            return .double(value)
        case let .color(red, green, blue):
            // Three doubles always make a valid structure.
            return .struct(DBusMessageArgument.Structure([.double(red), .double(green), .double(blue)])!)
        case let .strings(values):
            // Strings always make a valid array of strings.
            return .array(DBusMessageArgument.Array(type: .string, values.map { .string($0) })!)
        case let .stringPairs(pairs):
            // As do pairs of strings an array of them.
            let elements = pairs.map { pair in
                DBusMessageArgument.struct(DBusMessageArgument.Structure([.string(pair.first), .string(pair.second)])!)
            }
            return .array(DBusMessageArgument.Array(type: Self.pairType, elements)!)
        case let .stringTriples(triples):
            let elements = triples.map { triple in
                DBusMessageArgument.struct(DBusMessageArgument.Structure([
                    .string(triple.first), .string(triple.second), .string(triple.third),
                ])!)
            }
            return .array(DBusMessageArgument.Array(type: Self.tripleType, elements)!)
        }
    }

    /// A pair of strings: `(ss)`.
    private static let pairType = DBusSignature.ValueType.struct(DBusSignature.StructureType([.string, .string])!)

    /// Three strings: `(sss)`.
    private static let tripleType = DBusSignature.ValueType.struct(DBusSignature.StructureType([.string, .string, .string])!)

    /// Reads a message argument of one of the types the portal's values
    /// have, out of any variants around it. A color is three doubles.
    init?(_ argument: DBusMessageArgument) {
        switch argument {
        case let .variant(variant):
            self.init(variant.element)
        case let .uint32(value):
            self = .uint32(value)
        case let .int32(value):
            self = .int32(value)
        case let .string(value):
            self = .string(value)
        case let .boolean(value):
            self = .bool(value)
        case let .double(value):
            self = .double(value)
        case let .struct(structure):
            let components = structure.compactMap { element -> Double? in
                if case let .double(component) = element { return component }
                return nil
            }
            guard structure.count == 3, components.count == 3 else { return nil }
            self = .color(components[0], components[1], components[2])
        case let .array(array) where array.type == .string:
            self = .strings(array.compactMap(\.stringValue))
        case let .array(array) where array.type == Self.pairType:
            var pairs = [StringPair]()
            for element in array {
                guard case let .struct(structure) = element, structure.count == 2,
                      case let .string(first) = structure[0],
                      case let .string(second) = structure[1]
                else { return nil }
                pairs.append(StringPair(first, second))
            }
            self = .stringPairs(pairs)
        case let .array(array) where array.type == Self.tripleType:
            var triples = [StringTriple]()
            for element in array {
                guard case let .struct(structure) = element, structure.count == 3,
                      case let .string(first) = structure[0],
                      case let .string(second) = structure[1],
                      case let .string(third) = structure[2]
                else { return nil }
                triples.append(StringTriple(first, second, third))
            }
            self = .stringTriples(triples)
        default:
            return nil
        }
    }

    /// The value wrapped in a variant, as `Read` and `SettingChanged` send it.
    var variant: DBusMessageArgument {
        .variant(DBusMessageArgument.Variant(messageArgument))
    }
}

public extension AppearanceSettings {

    /// Namespaces to keys to values, as `ReadAll` returns them: `a{sa{sv}}`.
    static func readAllArgument(_ values: [String: [String: PortalValue]]) throws -> DBusMessageArgument {
        guard let innerType = DBusSignature.DictionaryType(key: .string, value: .variant) else {
            throw DBusProtocolError.invalidValue("Could not make the a{sv} type")
        }
        var namespaces = [DBusMessageArgument.Dictionary.Entry]()
        for (namespace, keys) in values.sorted(by: { $0.key < $1.key }) {
            let entries = keys.sorted(by: { $0.key < $1.key }).map { key, value in
                DBusMessageArgument.Dictionary.Entry(key: .string(key), value: value.variant)
            }
            guard let inner = DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, entries) else {
                throw DBusProtocolError.invalidValue("Could not build the settings of \(namespace)")
            }
            namespaces.append(DBusMessageArgument.Dictionary.Entry(key: .string(namespace), value: .dictionary(inner)))
        }
        guard let outer = DBusMessageArgument.Dictionary(keyType: .string, valueType: .dictionary(innerType), namespaces) else {
            throw DBusProtocolError.invalidValue("Could not build the settings dictionary")
        }
        return .dictionary(outer)
    }
}
