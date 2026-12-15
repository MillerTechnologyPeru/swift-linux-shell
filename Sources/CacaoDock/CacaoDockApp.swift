//
//  CacaoDockApp.swift
//  CacaoDock
//
//  The dock: launchers from desktop entries, running apps, and the trash.
//
//  It's a panel just off the bottom edge, in a window as wide as the screen
//  that takes the pointer only on the panel, and windows stay above what it
//  keeps. An icon's name shows over it under the pointer. Running apps come from the compositor's
//  window list: a dot marks a launcher whose app is open, clicking it
//  focuses the app's window, and apps without a launcher get icons of their
//  own after the launchers. Under CacaoWindowServer, an app's windows
//  minimize to its icon, and the icon's menu shows them in Exposé. The
//  menu also keeps an app in the dock or removes it. Minimized windows are
//  shown as small pictures before the trash, and a click brings one back.
//  The Apps icon, first, opens every installed app in a grid (AppGrid).
//  While Command-Tab switches apps, the dock shows them (AppSwitcherPanel).
//

import CacaoDrawing
import CacaoSDL
import CacaoShellKit
import Foundation

@main
struct CacaoDockApp: App {

    init() {
        // The Wayland app_id.
        SDLHost.appIdentifier = "org.pureswift.Cacao.Dock"
    }

    var body: some Scene {
        WindowGroup("Dock") {
            DockView()
        }
        // As wide as the screen, from the anchors, since a layer surface
        // keeps the size it opened with and the panel grows and shrinks with
        // what's in it. Taller than what it keeps, for the icons' names.
        .defaultSize(width: 1280, height: DockLayout.windowHeight)
        .windowLayer(
            .top,
            edges: [.bottom, .leading, .trailing],
            exclusiveZone: DockLayout.exclusiveZone,
            keyboardInteractivity: .none,
            namespace: "cacao-dock",
            // The dock draws its panel, seen through with effects on, and
            // nothing around it.
            isOpaque: false
        )

        // Every app, over the whole screen and everything on it, the menu
        // bar and the dock too, taking the keyboard for its search.
        Window("Apps", id: AppGrid.windowID) {
            AppGridWindow()
        }
        .defaultSize(width: 1280, height: 800)
        .windowLayer(
            .overlay,
            edges: [.top, .bottom, .leading, .trailing],
            exclusiveZone: -1,
            keyboardInteractivity: .exclusive,
            namespace: "cacao-apps",
            isOpaque: false
        )

        // The open apps while Command-Tab switches between them. The window
        // server keeps the keyboard.
        Window("App Switcher", id: AppSwitcherPanel.windowID) {
            AppSwitcherView()
        }
        .defaultSize(width: 1280, height: 800)
        .windowLayer(
            .overlay,
            edges: [.top, .bottom, .leading, .trailing],
            keyboardInteractivity: .none,
            namespace: "cacao-app-switcher",
            isOpaque: false
        )
    }
}

/// The apps the dock shows.
enum Launchers {

    /// Every installed app, for the launchers, and for naming running apps
    /// without one: kept up to date as apps are installed and removed.
    @MainActor static var installed: [DesktopEntry] { AppCatalog.shared.entries }

    /// Entries found after the others were read, by app ID; nil for an app
    /// that had none when it was first looked for.
    @MainActor private static var foundLater = [String: DesktopEntry?]()

    /// The entry of a running app: an installed one, or one written since
    /// the dock started, looked for once.
    @MainActor static func entry(forAppID appID: String) -> DesktopEntry? {
        if let entry = installed.first(where: { $0.matches(appID: appID) }) { return entry }
        if let known = foundLater[appID] { return known }
        let entry = DesktopEntry.named(appID)
        foundLater[appID] = .some(entry)
        return entry
    }

    /// A running app's name: its desktop entry's, or the end of its ID when
    /// it has none.
    @MainActor static func name(forAppID appID: String) -> String {
        entry(forAppID: appID)?.name ?? appID.split(separator: ".").last.map(String.init) ?? appID
    }

    /// Starts an app from its desktop entry, or one of its actions, in a
    /// terminal for an app that runs in one.
    @MainActor
    static func launch(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil) {
        guard AppLauncher.launch(entry, action: action) else { return }
        // One that's open shows another window, or none.
        if RunningWindows.shared.windows(of: entry).isEmpty {
            LaunchingApps.shared.started(entry)
        }
    }

    /// Shows the trash in Files, which takes `--trash` for it. A Files
    /// from before it knew the option opens its usual window.
    static func openTrash() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["files", "--trash"]
        do {
            try process.run()
        } catch {
            print("[CacaoDock] Could not open the trash: \(error)")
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

    /// Its desktop entry, when it has one: what keeping it in the dock
    /// keeps.
    let entry: DesktopEntry?

    /// None for an app that is running with every window closed.
    let windows: [RunningWindow]
}

struct DockView: View {

    /// How many minimized windows get a picture. The rest are still under
    /// their apps' icons.
    static let minimizedSlots = 3

    @ObservedObject var kept = KeptLaunchers.shared

    @ObservedObject var running = RunningWindows.shared

    /// The apps kept in the dock.
    var launchers: [DesktopEntry] { kept.entries }

    @ObservedObject var badges = LauncherBadges.shared

    /// The apps connected to the compositor, with or without a window.
    @ObservedObject var connected = ConnectedApps.shared

    /// Apps' own dock menus.
    @ObservedObject var menus = DockMenus.shared

    /// Pictures of the minimized windows.
    @ObservedObject var previews = WindowPreviews.shared

    /// The minimized windows that have a picture, in the order they
    /// opened, as many as there's room for.
    var minimizedWindows: [RunningWindow] {
        Array(running.windows.filter { $0.isMinimized && previews.images[$0.id] != nil }.prefix(Self.minimizedSlots))
    }

    /// The apps being started.
    @ObservedObject var launching = LaunchingApps.shared

    @ObservedObject var hiding = DockHiding.shared

    /// The screen's width, from the window's.
    @State private var width: CGFloat = 0

    /// The dock's sizes, for what's in it: the launchers, the other apps,
    /// the minimized windows, Apps and the trash.
    private var layout: DockLayout {
        DockLayout(
            iconCount: launchers.count + otherApps.count + minimizedWindows.count + 2,
            width: Double(width)
        )
    }

    /// The launcher being dragged to a new place, by its desktop file ID.
    @State private var dragged: String?

    /// How far it has been dragged along the dock.
    @State private var dragTranslation: CGFloat = 0

    /// The drag under way, with the launchers as they are.
    private var drag: LauncherDrag? {
        dragged.flatMap { drag(of: $0, translation: dragTranslation) }
    }

    private func drag(of id: String, translation: CGFloat) -> LauncherDrag? {
        guard let index = launchers.firstIndex(where: { $0.id == id }) else { return nil }
        return LauncherDrag(
            index: index,
            count: launchers.count,
            slot: layout.slot,
            translation: Double(translation)
        )
    }

    /// How far a launcher is drawn from its place while one is dragged.
    private func dragOffset(of entry: DesktopEntry) -> CGFloat {
        guard let drag, let place = launchers.firstIndex(where: { $0.id == entry.id }) else { return 0 }
        return CGFloat(drag.offset(at: place))
    }

    /// Dragging a launcher along the dock moves it to where it's dropped.
    private func reordering(_ entry: DesktopEntry) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                dragged = entry.id
                dragTranslation = value.translation.width
            }
            .onEnded { value in
                let drag = drag(of: entry.id, translation: value.translation.width)
                if let drag, launchers.indices.contains(drag.target) {
                    kept.move(entry, toPlaceOf: launchers[drag.target])
                }
                dragged = nil
                dragTranslation = 0
            }
    }

    @Environment(\.openWindow) private var openWindow

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        panel
            .padding(.bottom, DockLayout.margin)
            .offset(y: hiding.isHidden ? DockLayout.exclusiveZone : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            // At the screen's edge too, with the panel out of sight.
            .contentShape(Rectangle())
            .onHover { hiding.pointer(isInside: $0) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .environment(\.dockLayout, layout)
            .onChange(of: running.windows, initial: true) {
                DockLink.shared.setApps(openApps)
                for id in launching.bounces.keys {
                    if let entry = launchers.first(where: { $0.id == id }), !running.windows(of: entry).isEmpty {
                        launching.opened(id)
                    }
                }
                previews.follow(running.windows)
            }
            .onAppear {
                AppGrid.shared.openWindow = openWindow
                AppGrid.shared.dismissWindow = dismissWindow
                AppSwitcherPanel.shared.openWindow = openWindow
                AppSwitcherPanel.shared.dismissWindow = dismissWindow
            }
    }

    private var panel: some View {
        HStack(spacing: layout.spacing) {
            Button {
                AppGrid.shared.toggle()
            } label: {
                LauncherIcon(systemName: "square.grid.3x3")
            }
            .buttonStyle(DockButtonStyle())
            .dockLabel("Apps")
            ForEach(launchers, id: \.id) { entry in
                let state = badges.state(for: entry)
                LauncherButton(entry: entry, windows: running.windows(of: entry), state: state, menu: menus.menu(for: state),
                               runningID: badges.id(for: entry) ?? connected.id(for: entry),
                               bounce: launching.bounces[entry.id])
                    .offset(x: dragOffset(of: entry))
                    .zIndex(dragged == entry.id ? 1 : 0)
                    .highPriorityGesture(reordering(entry))
            }
            ForEach(otherApps) { app in
                Button {
                    if app.windows.isEmpty {
                        badges.activate(app.id, entry: app.entry)
                    } else {
                        Launchers.toggle(app.windows)
                    }
                } label: {
                    LauncherIcon(
                        systemName: "macwindow",
                        iconName: app.entry?.icon,
                        isRunning: true,
                        state: badges.state(forAppID: app.id),
                        linkID: Self.linkID(forAppID: app.id)
                    )
                }
                .buttonStyle(DockButtonStyle())
                .dockLabel(app.name)
                .iconMenu(windows: app.windows, entry: app.entry, menu: menus.menu(for: badges.state(forAppID: app.id)))
            }
            Rectangle()
                .fill(Color.primary.opacity(0.2))
                .frame(width: DockLayout.dividerWidth, height: layout.iconSize * 0.8)
            ForEach(minimizedWindows) { window in
                Button {
                    running.activate(window)
                } label: {
                    MinimizedWindowIcon(image: previews.images[window.id])
                }
                .buttonStyle(DockButtonStyle())
                .dockLabel(window.title ?? "")
            }
            Button {
                Launchers.openTrash()
            } label: {
                LauncherIcon(systemName: "trash", drawing: .trash)
            }
            .buttonStyle(DockButtonStyle())
            .dockLabel("Trash")
        }
        .padding(.horizontal, layout.padding)
        .padding(.top, layout.padding)
        .padding(.bottom, layout.bottomPadding)
        .background(DockPanel(cornerRadius: layout.cornerRadius))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { DockLink.shared.setPanel($0) }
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
        for app in otherApps where !app.windows.isEmpty {
            apps[Self.linkID(forAppID: app.id)] = [app.id]
        }
        return apps
    }

    /// Running apps that match no launcher, one per app_id, in the order
    /// they opened, then the apps still running with every window closed:
    /// those whose launcher entry is on the bus, which goes when they do,
    /// and those still connected to the compositor.
    var otherApps: [OtherApp] {
        var apps = [OtherApp]()
        for window in running.windows {
            guard let appID = window.appID, !appID.isEmpty,
                  !launchers.contains(where: { $0.matches(appID: appID) })
            else { continue }
            if let index = apps.firstIndex(where: { $0.id == appID }) {
                let app = apps[index]
                apps[index] = OtherApp(id: appID, name: app.name, entry: app.entry, windows: app.windows + [window])
            } else {
                // With no desktop entry, the app_id's last part: CacaoDemo for
                // org.pureswift.CacaoDemo.
                let entry = Launchers.entry(forAppID: appID)
                let name = Launchers.name(forAppID: appID)
                apps.append(OtherApp(id: appID, name: name, entry: entry, windows: [window]))
            }
        }
        for id in Set(badges.entries.keys).union(connected.appIDs).sorted() {
            guard !launchers.contains(where: { $0.matches(appID: id) }),
                  !apps.contains(where: { $0.id.lowercased() == id.lowercased() || $0.entry?.matches(appID: id) == true }),
                  // One the dock can name and draw.
                  let entry = Launchers.entry(forAppID: id)
            else { continue }
            apps.append(OtherApp(id: id, name: entry.name, entry: entry, windows: []))
        }
        return apps
    }
}

struct LauncherButton: View {

    let entry: DesktopEntry

    /// The app's open windows.
    let windows: [RunningWindow]

    /// Its badge, progress and urgency.
    let state: LauncherEntryState?

    /// The app's own dock menu.
    var menu: DockMenu? = nil

    /// The ID of the app's launcher entry while it has one: it is running,
    /// even with every window closed.
    var runningID: String? = nil

    /// While the app starts.
    var bounce: DockBounce? = nil

    @Environment(\.dockLayout) private var layout

    var body: some View {
        Button {
            if windows.isEmpty, let runningID {
                LauncherBadges.shared.activate(runningID, entry: entry)
            } else if windows.isEmpty {
                Launchers.launch(entry)
            } else {
                Launchers.toggle(windows)
            }
        } label: {
            LauncherIcon(
                // An app with no icon in the theme.
                systemName: "square.grid.2x2",
                iconName: entry.icon,
                isRunning: !windows.isEmpty || runningID != nil,
                state: state,
                linkID: DockView.linkID(for: entry)
            )
            .bouncing(bounce, height: layout.bounceHeight)
        }
        .buttonStyle(DockButtonStyle())
        // Out of the icon's way while it bounces.
        .dockLabel(bounce == nil ? entry.name : "")
        .iconMenu(windows: windows, entry: entry, menu: menu)
    }
}

extension View {

    /// An icon's menu: the app's own dock menu, when it has one, then an
    /// open app's windows in Exposé, under a compositor that takes the
    /// request, and keeping the app in the dock or removing it, for an app
    /// with a desktop entry. With none of them, there's no menu.
    @MainActor
    @ViewBuilder
    func iconMenu(windows: [RunningWindow], entry: DesktopEntry?, menu: DockMenu? = nil) -> some View {
        let exposeAppID = DockLink.shared.isAvailable ? windows.last?.appID : nil
        let menu = menu?.isEmpty == false ? menu : nil
        if exposeAppID != nil || entry != nil || menu != nil {
            contextMenu {
                if let menu {
                    DockMenuItems(menu: menu.root, address: menu.address)
                    if exposeAppID != nil || entry != nil {
                        Divider()
                    }
                }
                if let exposeAppID {
                    Button("Show All Windows") {
                        DockLink.shared.showExpose(.appWindows, appID: exposeAppID)
                    }
                }
                if let entry {
                    if KeptLaunchers.shared.contains(entry) {
                        Button("Remove from Dock") {
                            KeptLaunchers.shared.remove(entry)
                        }
                    } else {
                        Button("Keep in Dock") {
                            KeptLaunchers.shared.keep(entry)
                        }
                    }
                }
            }
        } else {
            self
        }
    }
}
