//
//  BluetoothStateTests.swift
//  CacaoShellKitTests
//

import DBus
import Testing
@testable import CacaoShellKit

private func path(_ string: String) -> DBusObjectPath {
    DBusObjectPath(rawValue: string)!
}

private let adapterInterface = "org.bluez.Adapter1"
private let deviceInterface = "org.bluez.Device1"

private func device(_ alias: String, paired: Bool = true, connected: Bool = false, icon: String = "") -> [String: DBusMessageArgument] {
    ["Alias": .string(alias), "Address": .string("00:11:22:33:44:55"), "Paired": .boolean(paired), "Connected": .boolean(connected), "Icon": .string(icon)]
}

@Test func computerWithoutBluetooth() {
    #expect(BluetoothState().adapter == nil)
    #expect(BluetoothState(objects: [:]).adapter == nil)
    // BlueZ running with no adapter.
    let state = BluetoothState(objects: [path("/org/bluez"): ["org.bluez.AgentManager1": [:]]])
    #expect(state.adapter == nil)
    #expect(state.devices.isEmpty)
}

@Test func bluetoothDevices() {
    let state = BluetoothState(objects: [
        path("/org/bluez"): ["org.bluez.AgentManager1": [:]],
        path("/org/bluez/hci0"): [adapterInterface: ["Powered": .boolean(true), "Alias": .string("computer")]],
        path("/org/bluez/hci0/dev_1"): [deviceInterface: device("Mouse", icon: "input-mouse")],
        path("/org/bluez/hci0/dev_2"): [
            deviceInterface: device("Headphones", connected: true, icon: "audio-headphones"),
            "org.bluez.Battery1": ["Percentage": .byte(80)],
        ],
        // In range once, never paired.
        path("/org/bluez/hci0/dev_3"): [deviceInterface: device("Someone's TV", paired: false)],
        path("/org/bluez/hci0/dev_4"): [deviceInterface: device("keyboard")],
        // No name of any kind but its address.
        path("/org/bluez/hci0/dev_5"): [deviceInterface: ["Alias": .string(""), "Address": .string("AA:BB"), "Paired": .boolean(true)]],
    ])
    #expect(state.adapter == path("/org/bluez/hci0"))
    #expect(state.isPowered)
    #expect(state.title == "Bluetooth: On")
    #expect(state.hasConnection)
    #expect(state.devices.map(\.name) == ["Headphones", "AA:BB", "keyboard", "Mouse"])
    #expect(state.devices[0].isConnected)
    #expect(state.devices[0].battery == 80)
    #expect(state.devices[0].title == "Headphones (80%)")
    #expect(state.devices[0].icon == "audio-headphones")
    #expect(state.devices[3].title == "Mouse")
    #expect(!state.devices[3].isConnected)
}

@Test func bluetoothOffAndTheFirstAdapter() {
    let state = BluetoothState(objects: [
        path("/org/bluez/hci1"): [adapterInterface: ["Powered": .boolean(true)]],
        path("/org/bluez/hci0"): [adapterInterface: ["Powered": .boolean(false)]],
    ])
    #expect(state.adapter == path("/org/bluez/hci0"))
    #expect(!state.isPowered)
    #expect(state.title == "Bluetooth: Off")
    #expect(!state.hasConnection)
}

@Test func bluetoothObjectsFromTheObjectManager() {
    let properties = DBusSignature.DictionaryType(key: .string, value: .variant)!
    let interfaces = DBusSignature.DictionaryType(key: .string, value: .dictionary(properties))!
    func object(_ name: String, _ values: [String: DBusMessageArgument]) -> DBusMessageArgument {
        .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .dictionary(properties), [
            .init(key: .string(name), value: .dictionary(DBusMessageArgument.Dictionary(keyType: .string, valueType: .variant, values.map {
                .init(key: .string($0.key), value: .variant(.init($0.value)))
            })!)),
        ])!)
    }
    let reply = DBusMessageArgument.dictionary(DBusMessageArgument.Dictionary(keyType: .objectPath, valueType: .dictionary(interfaces), [
        .init(key: .objectPath(path("/org/bluez/hci0")), value: object(adapterInterface, ["Powered": .boolean(true)])),
        .init(key: .objectPath(path("/org/bluez/hci0/dev_1")), value: object(deviceInterface, device("Mouse", connected: true))),
    ])!)
    #expect(String(reply.type) == "a{oa{sa{sv}}}")
    let state = BluetoothState(objects: BluetoothState.objects(reply))
    #expect(state.isPowered)
    #expect(state.devices.map(\.name) == ["Mouse"])
    #expect(state.devices[0].isConnected)
    #expect(BluetoothState.objects(nil).isEmpty)
}
