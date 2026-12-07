//
//  WiFiMenu.swift
//  CacaoMenuBar
//
//  Wi-Fi in the network's menu: a switch, the networks in range, and a
//  dialog for a network's password. All through NetworkManager.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The computer's Wi-Fi, read again every so often and after each change.
@MainActor
final class WiFi: ObservableObject {

    static let shared = WiFi()

    static let passwordWindowID = "wifi-password"

    /// How many networks the menu lists.
    static let listed = 10

    @Published private(set) var state = WiFiState()

    /// The network the dialog asks a password for.
    @Published private(set) var asking: WiFiNetwork?

    @Published var password = ""

    /// What went wrong joining, for the dialog.
    @Published private(set) var note = ""

    /// Opens and closes the dialog's window, from views that have them.
    var openWindow: OpenWindowAction?
    var dismissWindow: DismissWindowAction?

    private var control: WiFiControl?

    private var isStarted = false

    private init() { }

    /// Starts reading Wi-Fi. Without a system bus there is none.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        guard let connection = try? await DBusConnection.connect(to: .system) else { return }
        let control = WiFiControl(connection: connection)
        self.control = control
        var passes = 0
        while !Task.isCancelled {
            // Looks for networks again every third time: twice a minute.
            if passes % 3 == 0, state.isEnabled {
                await control.scan()
            }
            passes += 1
            await refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    /// Reads Wi-Fi now. The network's own changes call this too.
    func refresh() async {
        guard let control else { return }
        let state = await control.read()
        if state != self.state {
            self.state = state
        }
    }

    // MARK: From the menu

    func setEnabled(_ isEnabled: Bool) {
        guard let control else { return }
        Task {
            do {
                try await control.setEnabled(isEnabled)
            } catch {
                print("[CacaoMenuBar] Wi-Fi didn't turn \(isEnabled ? "on" : "off"): \(error)")
            }
            await refreshSoon()
        }
    }

    /// Joins a network, asking for its password first when it needs one.
    func choose(_ network: WiFiNetwork) {
        guard !network.isActive, network.canJoin else { return }
        if network.needsPassword {
            asking = network
            password = ""
            note = ""
            openWindow?(id: Self.passwordWindowID)
        } else {
            join(network, password: nil)
        }
    }

    // MARK: From the dialog

    func submit() {
        guard let asking, !password.isEmpty else { return }
        let password = password
        self.password = ""
        note = "Joining…"
        join(asking, password: password)
    }

    func cancel() {
        asking = nil
        password = ""
        dismissWindow?(id: Self.passwordWindowID)
    }

    private func join(_ network: WiFiNetwork, password: String?) {
        guard let control else { return }
        Task {
            do {
                try await control.join(network, password: password)
                if asking?.ssid == network.ssid {
                    cancel()
                }
            } catch {
                print("[CacaoMenuBar] Didn't join \(network.ssid): \(error)")
                if asking?.ssid == network.ssid {
                    note = "The network couldn't be joined."
                }
            }
            await refreshSoon()
        }
    }

    /// NetworkManager takes a moment to say what a change did.
    private func refreshSoon() async {
        await refresh()
        try? await Task.sleep(for: .seconds(2))
        await refresh()
    }
}

/// Wi-Fi's part of the network's menu: the switch, and the networks in
/// range with a check by the one the computer is on. A network that asks
/// for a password first ends with an ellipsis, and one the menu bar can't
/// join is dimmed. A computer with no Wi-Fi has none of it.
struct WiFiMenuItems: View {

    @ObservedObject var wifi = WiFi.shared

    var body: some View {
        let state = wifi.state
        if state.hasDevice {
            Divider()
            Button(state.isEnabled ? "Turn Wi-Fi Off" : "Turn Wi-Fi On") {
                wifi.setEnabled(!state.isEnabled)
            }
            if state.isEnabled, !state.networks.isEmpty {
                Divider()
                ForEach(state.networks.prefix(WiFi.listed)) { network in
                    Button(Self.title(network)) {
                        wifi.choose(network)
                    }
                    .disabled(!network.canJoin)
                }
            }
        }
    }

    static func title(_ network: WiFiNetwork) -> String {
        (network.isActive ? "✓ " : "    ") + network.ssid + (network.needsPassword ? "…" : "")
    }
}

/// Asks for a Wi-Fi network's password.
struct WiFiPasswordDialog: View {

    @ObservedObject var wifi = WiFi.shared

    @FocusState private var isFocused: Bool

    var body: some View {
        if let network = wifi.asking {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "wifi")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("The Wi-Fi network “\(network.ssid)” needs a password")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("The password is kept for the next time.")
                            .foregroundStyle(.secondary)
                    }
                }
                SecureField("Password", text: $wifi.password)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit {
                        wifi.submit()
                    }
                Text(wifi.note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        wifi.cancel()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Join") {
                        wifi.submit()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(wifi.password.isEmpty)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                isFocused = true
            }
        }
    }
}
