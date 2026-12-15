//
//  AppSwitcherPanel.swift
//  CacaoDock
//
//  The open apps in a row over everything while Command-Tab switches
//  between them, the picked one marked and named. The window server does the
//  switching and tells the dock what to show; see AppSwitcher.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// What the window server says of the switching, and the panel's window.
@MainActor
final class AppSwitcherPanel: ObservableObject {

    static let shared = AppSwitcherPanel()

    static let windowID = "app-switcher"

    /// How long the keys are held before the panel opens, so that pressing
    /// and letting them go at once switches with nothing shown.
    static let delay = Duration.milliseconds(150)

    @Published private(set) var switcher = AppSwitcher()

    /// Set by the dock's view, which has the actions.
    var openWindow: OpenWindowAction?

    var dismissWindow: DismissWindowAction?

    private var isOpen = false

    private var opening: Task<Void, Never>?

    private init() {
        Task { await follow() }
    }

    private func show(_ switcher: AppSwitcher) {
        guard !switcher.apps.isEmpty else {
            opening?.cancel()
            opening = nil
            if isOpen {
                isOpen = false
                dismissWindow?(id: Self.windowID)
            }
            return
        }
        self.switcher = switcher
        guard !isOpen, opening == nil else { return }
        opening = Task {
            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled else { return }
            opening = nil
            isOpen = true
            openWindow?(id: Self.windowID)
        }
    }

    private func follow() async {
        do {
            let connection = try await DBusConnection.connect(to: .session)
            guard try await connection.nameHasOwner(ShellDBus.windowServerName) else { return }
            let owner = try await connection.getNameOwner(ShellDBus.windowServerName)
            let changes = try await connection.signals(
                interface: ShellDBus.windowServerInterface,
                member: AppSwitcher.appSwitcherChanged,
                sender: owner
            )
            for await message in changes {
                if let switcher = AppSwitcher(arguments: message.arguments) {
                    show(switcher)
                }
            }
            // Kept for as long as it's followed.
            _ = connection
        } catch {
            print("[CacaoDock] Command-Tab won't show the apps: \(error)")
        }
    }
}

/// The panel, in the middle of the screen.
struct AppSwitcherView: View {

    @ObservedObject var panel = AppSwitcherPanel.shared

    @ObservedObject var icons = Icons.shared

    @ObservedObject var effects = Effects.shared

    @Environment(\.colorScheme) private var colorScheme

    /// The most an app takes across; less when there are too many to fit.
    static let cellWidth: CGFloat = 104

    /// Apps' icons, in the size they're found in.
    static let iconSize: CGFloat = 64

    static let padding: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            let apps = panel.switcher.apps
            let room = geometry.size.width - Self.padding * 4
            let cell = min(Self.cellWidth, room / CGFloat(max(apps.count, 1)))
            HStack(spacing: 0) {
                ForEach(Array(apps.enumerated()), id: \.element) { index, app in
                    self.cell(app, width: cell, isPicked: index == panel.switcher.index)
                }
            }
            .padding(Self.padding)
            .background {
                RoundedRectangle(cornerRadius: 20)
                    .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.97))
                    .opacity(effects.isOn ? 0.92 : 1)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func cell(_ app: String, width: CGFloat, isPicked: Bool) -> some View {
        let entry = Launchers.entry(forAppID: app)
        let iconSize = min(Self.iconSize, max(width - 16, 16))
        return VStack(spacing: 8) {
            Group {
                if let icon = icons.icon(named: entry?.icon, size: Int(Self.iconSize)) {
                    Image(pngData: icon.png, scale: icon.scale * Self.iconSize / iconSize)
                } else {
                    Image(systemName: "macwindow")
                        .font(.system(size: iconSize * 0.7))
                }
            }
            .frame(width: iconSize, height: iconSize)
            .padding(min(10, (width - iconSize) / 2))
            .background {
                if isPicked {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.accentColor.opacity(0.3))
                }
            }
            // Only the picked app's, as on the Mac; the others keep its room.
            Text(Launchers.name(forAppID: app))
                .font(.system(size: 12))
                .lineLimit(1)
                .opacity(isPicked ? 1 : 0)
        }
        .frame(width: width)
    }
}
