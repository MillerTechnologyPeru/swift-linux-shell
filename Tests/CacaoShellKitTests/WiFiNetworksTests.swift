//
//  WiFiNetworksTests.swift
//  CacaoShellKitTests
//

import DBus
import Testing
@testable import CacaoShellKit

private func path(_ string: String) -> DBusObjectPath {
    DBusObjectPath(rawValue: string)!
}

private func bytes(_ string: String) -> DBusMessageArgument {
    .array(DBusMessageArgument.Array(type: .byte, string.utf8.map { .byte($0) })!)
}

private func accessPoint(
    _ number: Int,
    ssid: String,
    strength: UInt8,
    flags: UInt32 = 0,
    wpa: UInt32 = 0,
    rsn: UInt32 = 0,
    isActive: Bool = false
) -> WiFiState.AccessPoint {
    WiFiState.AccessPoint(
        path: path("/org/freedesktop/NetworkManager/AccessPoint/\(number)"),
        device: path("/org/freedesktop/NetworkManager/Devices/2"),
        properties: [
            "Ssid": bytes(ssid),
            "Strength": .byte(strength),
            "Flags": .uint32(flags),
            "WpaFlags": .uint32(wpa),
            "RsnFlags": .uint32(rsn),
        ],
        isActive: isActive
    )
}

@Test func wifiSecurityFromAccessPointFlags() {
    #expect(WiFiNetwork.security(flags: 0, wpa: 0, rsn: 0) == .open)
    // WPA2 with a shared password.
    #expect(WiFiNetwork.security(flags: 1, wpa: 0, rsn: 0x188) == .password)
    // WPA and WPA2 together.
    #expect(WiFiNetwork.security(flags: 1, wpa: 0x144, rsn: 0x188) == .password)
    // WPA3 alone, and with WPA2, which the password kind joins.
    #expect(WiFiNetwork.security(flags: 1, wpa: 0, rsn: 0x488) == .sae)
    #expect(WiFiNetwork.security(flags: 1, wpa: 0, rsn: 0x588) == .password)
    // An organization's.
    #expect(WiFiNetwork.security(flags: 1, wpa: 0, rsn: 0x288) == .other)
    // WEP.
    #expect(WiFiNetwork.security(flags: 1, wpa: 0, rsn: 0) == .other)
}

@Test func wifiNetworksFromAccessPoints() {
    let saved = ["Home": path("/org/freedesktop/NetworkManager/Settings/4")]
    let networks = WiFiState.networks(from: [
        accessPoint(1, ssid: "Cafe", strength: 80),
        accessPoint(2, ssid: "Home", strength: 40, flags: 1, rsn: 0x188, isActive: true),
        // The same network, nearer, on another access point.
        accessPoint(3, ssid: "Home", strength: 90, flags: 1, rsn: 0x188),
        accessPoint(4, ssid: "Neighbor", strength: 60, flags: 1, rsn: 0x188),
        accessPoint(5, ssid: "Neighbor", strength: 75, flags: 1, rsn: 0x188),
        // One that hides its name.
        accessPoint(6, ssid: "", strength: 99),
        accessPoint(7, ssid: "Office", strength: 130, flags: 1, rsn: 0x288),
    ], saved: saved)
    #expect(networks.map(\.ssid) == ["Home", "Office", "Cafe", "Neighbor"])
    // The one the computer is on stands for its network.
    #expect(networks[0].isActive)
    #expect(networks[0].strength == 40)
    #expect(networks[0].accessPoint == path("/org/freedesktop/NetworkManager/AccessPoint/2"))
    #expect(networks[0].saved == saved["Home"])
    #expect(!networks[0].needsPassword)
    #expect(networks[0].canJoin)
    #expect(networks[1].strength == 100)
    #expect(!networks[1].canJoin)
    #expect(!networks[1].needsPassword)
    #expect(networks[2].security == .open)
    #expect(networks[2].canJoin)
    #expect(!networks[2].needsPassword)
    // The stronger of two.
    #expect(networks[3].strength == 75)
    #expect(networks[3].accessPoint == path("/org/freedesktop/NetworkManager/AccessPoint/5"))
    #expect(networks[3].needsPassword)
}

@Test func savedWifiConnectionsName() throws {
    let groupType = DBusSignature.DictionaryType(key: .string, value: .variant)!
    func settings(_ groups: [String: [String: DBusMessageArgument]]) -> DBusMessageArgument {
        .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .dictionary(groupType), groups.map { name, values in
            .init(key: .string(name), value: .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, values.map {
                .init(key: .string($0.key), value: .variant(.init($0.value)))
            })!))
        })!)
    }
    let wifi = settings([
        "connection": ["id": .string("Home"), "type": .string("802-11-wireless")],
        "802-11-wireless": ["ssid": bytes("Home"), "mode": .string("infrastructure")],
    ])
    #expect(WiFiControl.savedSSID(wifi) == "Home")
    let wired = settings(["connection": ["id": .string("Wired"), "type": .string("802-3-ethernet")]])
    #expect(WiFiControl.savedSSID(wired) == nil)
    #expect(WiFiControl.savedSSID(nil) == nil)
}

@Test func newWifiConnections() throws {
    var network = WiFiNetwork(
        ssid: "Neighbor",
        strength: 75,
        security: .password,
        accessPoint: path("/org/freedesktop/NetworkManager/AccessPoint/5"),
        device: path("/org/freedesktop/NetworkManager/Devices/2")
    )
    func security(_ argument: DBusMessageArgument) -> [String: String] {
        guard case let .dictionary(groups) = argument else { return [:] }
        var values: [String: String] = [:]
        for group in groups where group.key.stringValue == "802-11-wireless-security" {
            guard case let .dictionary(entries) = group.value else { continue }
            for entry in entries {
                values[entry.key.stringValue ?? ""] = entry.value.stringValue
            }
        }
        return values
    }
    let withPassword = try WiFiControl.newConnection(for: network, password: "secret")
    #expect(String(withPassword.type) == "a{sa{sv}}")
    #expect(security(withPassword) == ["key-mgmt": "wpa-psk", "psk": "secret"])
    network.security = .sae
    #expect(security(try WiFiControl.newConnection(for: network, password: "secret")) == ["key-mgmt": "sae", "psk": "secret"])
    // An open one says nothing: NetworkManager has it all.
    network.security = .open
    let open = try WiFiControl.newConnection(for: network, password: nil)
    #expect(String(open.type) == "a{sa{sv}}")
    #expect(security(open).isEmpty)
}
