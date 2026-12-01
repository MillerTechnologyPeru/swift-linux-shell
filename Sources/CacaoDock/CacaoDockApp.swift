//
//  CacaoDockApp.swift
//  CacaoDock
//
//  The dock: launchers from desktop entries, running apps, and the trash.
//
//  It sits in the top layer of the screen, centered on the bottom edge,
//  and windows stay above it. Running apps come from the compositor's
//  window list: a dot marks a launcher whose app is open, clicking it
//  focuses the app's window, and apps without a launcher get icons of their
//  own after the launchers. Under CacaoWindowServer, an app's windows
//  minimize to its icon, and the icon's menu shows them in Exposé.
//

import CacaoSDL
import CacaoShellKit
import Foundation

@main
struct CacaoDockApp: App {

    /// Read once, since the dock's width depends on how many there are.
    let launchers = Launchers.load()

    init() {
        // The Wayland app_id.
        SDLHost.appIdentifier = "org.pureswift.Cacao.Dock"
    }

    var body: some Scene {
        WindowGroup("Dock") {
            DockView(launchers: launchers)
        }
        // Anchored to the bottom edge alone, so centered along it. A layer
        // surface keeps the size it opened with, so it has room for a few
        // running apps without launchers, and the trash.
        .defaultSize(
            width: DockView.width(iconCount: launchers.count + DockView.otherAppSlots + 1),
            height: DockView.height
        )
        .windowLayer(
            .top,
            edges: .bottom,
            exclusiveZone: DockView.height,
            keyboardInteractivity: .none,
            namespace: "cacao-dock"
        )
    }
}

/// The apps the dock shows.
enum Launchers {

    /// How many launchers fit until pinning is configurable.
    static let limit = 12

    /// Every installed app, for naming running apps without a launcher.
    static let installed = DesktopEntry.installed()

    static func load() -> [DesktopEntry] {
        Array(
            installed
                .filter { !$0.noDisplay && $0.commandLine != nil }
                .prefix(limit)
        )
    }

    /// Starts an app from its desktop entry.
    static func launch(_ entry: DesktopEntry) {
        guard let commandLine = entry.commandLine else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = commandLine
        do {
            try process.run()
        } catch {
            print("[CacaoDock] Could not launch \(entry.id): \(error)")
        }
    }

    /// Focuses an app's window, or minimizes it if it already has focus,
    /// as a dock does.
    @MainActor
    static func toggle(_ windows: [RunningWindow]) {
        let running = RunningWindows.shared
        if let focused = windows.first(where: \.isActivated), !focused.isMinimized {
            running.minimize(focused)
        } else if let window = windows.last {
            running.activate(window)
        }
    }
}

/// A running app with no launcher in the dock.
struct OtherApp: Identifiable {

    /// Its app_id.
    let id: String

    let name: String

    let windows: [RunningWindow]
}

struct DockView: View {

    static let height: CGFloat = 84

    static let spacing: CGFloat = 8

    static let padding: CGFloat = 8

    static let dividerWidth: CGFloat = 1

    /// How many running apps without launchers get an icon.
    static let otherAppSlots = 4

    /// The width that fits some icons and the divider.
    static func width(iconCount: Int) -> CGFloat {
        let icons = CGFloat(iconCount)
        // Between the icons, and one more for the divider.
        let gaps = icons
        return padding * 2 + icons * LauncherIcon.width + dividerWidth + gaps * spacing
    }

    let launchers: [DesktopEntry]

    @ObservedObject var running = RunningWindows.shared

    @ObservedObject var badges = LauncherBadges.shared

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(launchers, id: \.id) { entry in
                LauncherButton(entry: entry, windows: running.windows(of: entry), state: badges.state(for: entry))
            }
            ForEach(otherApps) { app in
                Button {
                    Launchers.toggle(app.windows)
                } label: {
                    LauncherIcon(
                        systemName: "macwindow",
                        title: app.name,
                        isRunning: true,
                        state: badges.state(forAppID: app.id),
                        linkID: Self.linkID(forAppID: app.id)
                    )
                }
                .buttonStyle(.plain)
                .help(app.windows.last?.title ?? app.name)
                .exposeMenu(for: app.windows)
            }
            Divider()
                .frame(width: Self.dividerWidth, height: 48)
            LauncherIcon(systemName: "trash", title: "Trash")
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: running.windows, initial: true) {
            DockLink.shared.setApps(openApps)
        }
    }

    /// An icon's ID for the dock's link to the compositor.
    static func linkID(for entry: DesktopEntry) -> String {
        "launcher:" + entry.id
    }

    static func linkID(forAppID appID: String) -> String {
        "app:" + appID
    }

    /// The `app_id`s of each icon's open windows, by the icon's ID: whose
    /// windows minimize to which icon.
    var openApps: [String: Set<String>] {
        var apps = [String: Set<String>]()
        for entry in launchers {
            let appIDs = Set(running.windows(of: entry).compactMap(\.appID))
            if !appIDs.isEmpty {
                apps[Self.linkID(for: entry)] = appIDs
            }
        }
        for app in otherApps {
            apps[Self.linkID(forAppID: app.id)] = [app.id]
        }
        return apps
    }

    /// Running apps that match no launcher, one per app_id, in the order
    /// they opened.
    var otherApps: [OtherApp] {
        var apps = [OtherApp]()
        for window in running.windows {
            guard let appID = window.appID, !appID.isEmpty,
                  !launchers.contains(where: { $0.matches(appID: appID) })
            else { continue }
            if let index = apps.firstIndex(where: { $0.id == appID }) {
                apps[index] = OtherApp(id: appID, name: apps[index].name, windows: apps[index].windows + [window])
            } else {
                // With no desktop entry, the app_id's last part: CacaoDemo for
                // org.pureswift.CacaoDemo.
                let name = Launchers.installed.first { $0.matches(appID: appID) }?.name
                    ?? appID.split(separator: ".").last.map(String.init) ?? appID
                apps.append(OtherApp(id: appID, name: name, windows: [window]))
            }
        }
        return Array(apps.prefix(Self.otherAppSlots))
    }
}

struct LauncherButton: View {

    let entry: DesktopEntry

    /// The app's open windows.
    let windows: [RunningWindow]

    /// Its badge, progress and urgency.
    let state: LauncherEntryState?

    var body: some View {
        Button {
            if windows.isEmpty {
                Launchers.launch(entry)
            } else {
                Launchers.toggle(windows)
            }
        } label: {
            // Icon themes come with Cacao's icon theme lookup.
            LauncherIcon(
                systemName: "square.grid.2x2",
                title: entry.name,
                isRunning: !windows.isEmpty,
                state: state,
                linkID: DockView.linkID(for: entry)
            )
        }
        .buttonStyle(.plain)
        .help(entry.comment ?? entry.name)
        .exposeMenu(for: windows)
    }
}

extension View {

    /// An open app's menu on its icon: its windows in Exposé. Without
    /// open windows, or a compositor that takes the request, there's no
    /// menu.
    @MainActor
    @ViewBuilder
    func exposeMenu(for windows: [RunningWindow]) -> some View {
        if let appID = windows.last?.appID, DockLink.shared.isAvailable {
            contextMenu {
                Button("Show All Windows") {
                    DockLink.shared.showExpose(.appWindows, appID: appID)
                }
            }
        } else {
            self
        }
    }
}

struct LauncherIcon: View {

    /// Every icon's width, so the dock's width can be worked out.
    static let width: CGFloat = 56

    let systemName: String

    let title: String

    var isRunning = false

    /// The app's badge, progress and urgency.
    var state: LauncherEntryState? = nil

    /// The icon's ID for the dock's link to the compositor, when an app's
    /// windows minimize to it.
    var linkID: String? = nil

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: systemName)
                .font(.system(size: 32))
                .frame(width: 48, height: 48)
                // Where the app's windows minimize to.
                .onGeometryChange(for: CGRect.self) { geometry in
                    geometry.frame(in: .global)
                } action: { frame in
                    if let linkID {
                        DockLink.shared.setFrame(frame, forIcon: linkID)
                    }
                }
                // An app that wants attention.
                .background {
                    if state?.isUrgent == true {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.orange.opacity(0.35))
                    }
                }
                .overlay(alignment: .bottom) {
                    if let state, state.isProgressVisible {
                        ProgressView(value: state.progress)
                            .frame(width: 40)
                            .offset(y: 2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let badge = state?.badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Capsule().fill(Color.red))
                            .offset(x: 4, y: -4)
                    }
                }
            Text(title)
                .font(.system(size: 9))
                .lineLimit(1)
            // Marks an open app.
            Circle()
                .frame(width: 4, height: 4)
                .opacity(isRunning ? 1 : 0)
        }
        .frame(width: Self.width)
    }
}
