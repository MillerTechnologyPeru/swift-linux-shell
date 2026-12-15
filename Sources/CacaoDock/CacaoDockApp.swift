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
        // Anchored to the bottom edge alone, so centered along it. A layer
        // surface keeps the size it opened with, so it has room for a few
        // running apps without launchers, some minimized windows, and the
        // trash.
        .defaultSize(
            // The launchers and running apps, the minimized windows, the
            // trash, and the Apps icon.
            width: DockView.width(iconCount: KeptLaunchers.shared.capacity + DockView.minimizedSlots + 2),
            height: DockView.height
        )
        .windowLayer(
            .top,
            edges: .bottom,
            exclusiveZone: DockView.height,
            keyboardInteractivity: .none,
            namespace: "cacao-dock",
            // The dock draws what it's on, seen through with effects on.
            isOpaque: false
        )

        // Every app, over the whole screen and everything on it, taking
        // the keyboard for its search.
        Window("Apps", id: AppGrid.windowID) {
            AppGridWindow()
        }
        .defaultSize(width: 1280, height: 800)
        .windowLayer(
            .overlay,
            edges: [.top, .bottom, .leading, .trailing],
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

    /// How many launchers the dock has room for at the least, so one that
    /// opens with a few has room for apps kept or running later.
    static let minimumRoom = 12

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
    static func launch(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil) {
        AppLauncher.launch(entry, action: action)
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

    static let height: CGFloat = 84

    static let spacing: CGFloat = 8

    static let padding: CGFloat = 8

    static let dividerWidth: CGFloat = 1

    /// How many running apps without launchers get an icon.
    static let otherAppSlots = 4

    /// How many minimized windows get a picture. The rest are still under
    /// their apps' icons.
    static let minimizedSlots = 3

    /// The width that fits some icons and the divider.
    static func width(iconCount: Int) -> CGFloat {
        let icons = CGFloat(iconCount)
        // Between the icons, and one more for the divider.
        let gaps = icons
        return padding * 2 + icons * LauncherIcon.width + dividerWidth + gaps * spacing
    }

    @ObservedObject var kept = KeptLaunchers.shared

    @ObservedObject var icons = Icons.shared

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
            slot: Double(LauncherIcon.width + Self.spacing),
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
        HStack(spacing: Self.spacing) {
            Button {
                AppGrid.shared.toggle()
            } label: {
                LauncherIcon(systemName: "square.grid.3x3", title: "Apps")
            }
            .buttonStyle(.plain)
            .help("Apps")
            ForEach(launchers, id: \.id) { entry in
                let state = badges.state(for: entry)
                LauncherButton(entry: entry, windows: running.windows(of: entry), state: state, menu: menus.menu(for: state),
                               runningID: badges.id(for: entry) ?? connected.id(for: entry))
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
                        icon: icons.icon(named: app.entry?.icon, size: 48),
                        title: app.name,
                        isRunning: true,
                        state: badges.state(forAppID: app.id),
                        linkID: Self.linkID(forAppID: app.id)
                    )
                }
                .buttonStyle(.plain)
                .help(app.windows.last?.title ?? app.name)
                .iconMenu(windows: app.windows, entry: app.entry, menu: menus.menu(for: badges.state(forAppID: app.id)))
            }
            Divider()
                .frame(width: Self.dividerWidth, height: 48)
            ForEach(minimizedWindows) { window in
                Button {
                    running.activate(window)
                } label: {
                    MinimizedWindowIcon(title: window.title ?? "", image: previews.images[window.id])
                }
                .buttonStyle(.plain)
                .help(window.title ?? "")
            }
            Button {
                Launchers.openTrash()
            } label: {
                LauncherIcon(systemName: "trash", title: "Trash", drawing: .trash)
            }
            .buttonStyle(.plain)
            .help("Trash")
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BarBackground())
        .onChange(of: running.windows, initial: true) {
            DockLink.shared.setApps(openApps)
            previews.follow(running.windows)
        }
        .onAppear {
            AppGrid.shared.openWindow = openWindow
            AppGrid.shared.dismissWindow = dismissWindow
            AppSwitcherPanel.shared.openWindow = openWindow
            AppSwitcherPanel.shared.dismissWindow = dismissWindow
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
        // The room the launchers leave.
        return Array(apps.prefix(max(kept.capacity - launchers.count, 0)))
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

    @ObservedObject var icons = Icons.shared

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
                icon: icons.icon(named: entry.icon, size: 48),
                title: entry.name,
                isRunning: !windows.isEmpty || runningID != nil,
                state: state,
                linkID: DockView.linkID(for: entry)
            )
        }
        .buttonStyle(.plain)
        .help(entry.comment ?? entry.name)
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

/// A minimized window in the dock: its picture, as large as fits where an
/// icon would be, over its title.
struct MinimizedWindowIcon: View {

    let title: String

    let image: Image?

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 48, height: 48)
            Text(title)
                .font(.system(size: 9))
                .lineLimit(1)
            // Where an open app's mark is, so the picture lines up with the
            // icons.
            Circle()
                .frame(width: 4, height: 4)
                .opacity(0)
        }
        .frame(width: LauncherIcon.width)
    }
}

struct LauncherIcon: View {

    /// Every icon's width, so the dock's width can be worked out.
    static let width: CGFloat = 56

    let systemName: String

    /// The app's icon from the icon theme, shown in place of the symbol.
    var icon: ThemedIcon? = nil

    let title: String

    var isRunning = false

    /// The app's badge, progress and urgency.
    var state: LauncherEntryState? = nil

    /// The icon's ID for the dock's link to the compositor, when an app's
    /// windows minimize to it.
    var linkID: String? = nil

    /// One of the desktop's own drawings, shown in place of the symbol.
    var drawing: VectorDrawing? = nil

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let drawing {
                    DrawingShape(drawing: drawing)
                } else if let state, let pixels = state.iconPixelWidth {
                    // What the app drew for its icon, such as a Mac app's
                    // dock tile view, at the icon's size.
                    Image(pngData: Data(state.icon), scale: CGFloat(pixels) / 48)
                } else if let icon {
                    Image(pngData: icon.png, scale: icon.scale)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 32))
                }
            }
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
