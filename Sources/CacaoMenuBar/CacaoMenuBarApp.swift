//
//  CacaoMenuBarApp.swift
//  CacaoMenuBar
//
//  The menu bar: the focused app's menus at the left, other apps' status
//  items and the clock at the right.
//
//  It sits in the top layer of the screen along the top edge, and windows
//  stay below it. It shows the focused app's name and its menus, read over
//  com.canonical.dbusmenu.
//

import CacaoDBusMenu
import CacaoSDL
import CacaoShellKit
import Foundation

@main
struct CacaoMenuBarApp: App {

    init() {
        // The Wayland app_id.
        SDLHost.appIdentifier = "org.pureswift.Cacao.MenuBar"
        // Its windows are the shell's, not an app's: no menus of its own.
        SDLHost.exportsMenus = false
    }

    var body: some Scene {
        WindowGroup("Menu Bar") {
            MenuBarView()
        }
        // The width is the screen's, from the anchors. There's a bar on
        // every screen, each the same.
        .defaultSize(width: 1280, height: MenuBarView.height)
        .windowLayer(
            .top,
            edges: [.top, .leading, .trailing],
            exclusiveZone: MenuBarView.height,
            namespace: "cacao-menu-bar",
            screens: .all,
            // The bar draws what it's on, seen through with effects on.
            isOpaque: false
        )

        // The system menu's windows: in the middle of the screen, over
        // everything, and not among apps' windows, so neither the dock nor
        // the menu bar takes them for an app's.
        WindowGroup("Confirm", for: SessionAction.self) { $action in
            SessionConfirmation(action: action ?? .logOut)
        }
        .defaultSize(width: 420, height: 160)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .exclusive, namespace: "cacao-dialog")

        Window("Force Quit Applications", id: SystemActions.forceQuitWindowID) {
            ForceQuitView()
        }
        .defaultSize(width: 400, height: 320)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .exclusive, namespace: "cacao-dialog")

        // Apps' notifications, below the menu bar at the right; they
        // never take the keyboard.
        Window("Notification", id: Notifications.bannerWindowID) {
            NotificationBanner()
        }
        .defaultSize(width: 360, height: 120)
        .windowLayer(
            .overlay,
            edges: [.top, .trailing],
            margins: EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 12),
            keyboardInteractivity: .none,
            namespace: "cacao-notification"
        )

        // The volume or a brightness, as the keyboard's keys change it:
        // above the dock, and gone by itself.
        Window("Level", id: LevelDisplay.windowID) {
            LevelDisplayView()
        }
        .defaultSize(width: LevelDisplayView.width, height: LevelDisplayView.height)
        .windowLayer(
            .overlay,
            edges: [.bottom],
            margins: EdgeInsets(top: 0, leading: 0, bottom: 32, trailing: 0),
            keyboardInteractivity: .none,
            namespace: "cacao-level",
            isOpaque: false
        )

        // A password asked for an app, as the session's polkit agent.
        Window("Authentication", id: Authentication.windowID) {
            AuthenticationDialog()
        }
        .defaultSize(width: 440, height: 250)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .exclusive, namespace: "cacao-dialog")

        // A Wi-Fi network's password, from the network's menu.
        Window("Wi-Fi Password", id: WiFi.passwordWindowID) {
            WiFiPasswordDialog()
        }
        .defaultSize(width: 440, height: 230)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .exclusive, namespace: "cacao-dialog")

        Window("About This Computer", id: SystemActions.aboutWindowID) {
            AboutView()
        }
        .defaultSize(width: 320, height: 240)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .onDemand, namespace: "cacao-dialog")

        // About an app that serves no menu of its own, from the default
        // app menu.
        Window("About", id: AboutApp.windowID) {
            AboutAppView()
        }
        // Room for a summary of three lines.
        .defaultSize(width: 320, height: 300)
        .windowLayer(.overlay, edges: [], keyboardInteractivity: .onDemand, namespace: "cacao-dialog")
    }
}

struct MenuBarView: View {

    static let height: CGFloat = 28

    @ObservedObject var appMenus = AppMenus.shared

    @Environment(\.openWindow) private var openWindow

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack(spacing: 8) {
            SystemMenu()
            HStack(spacing: 0) {
                // The app menu, in bold: the app's own when it serves one,
                // else the default one, or the desktop's with no window
                // focused.
                if let appMenu = appMenus.appMenu {
                    BarMenu(menu: appMenu, isAppMenu: true, title: appMenus.entryName)
                } else if let appName = appMenus.appName {
                    DefaultAppMenu(appName: appName)
                } else {
                    Text("Desktop")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
                ForEach(appMenus.otherMenus) { menu in
                    BarMenu(menu: menu, isAppMenu: false)
                }
            }
            .menuStyle(.borderlessButton)
            Spacer()
            StatusArea()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .background(BarBackground())
        .onAppear {
            // The menu bar shows apps' notifications.
            let notifications = Notifications.shared
            notifications.openWindow = openWindow
            notifications.dismissWindow = dismissWindow
            Task {
                await notifications.start()
            }
            // And asks for the passwords polkit wants.
            let authentication = Authentication.shared
            authentication.openWindow = openWindow
            authentication.dismissWindow = dismissWindow
            Task {
                await authentication.start()
            }
            // And joins Wi-Fi networks.
            let wifi = WiFi.shared
            wifi.openWindow = openWindow
            wifi.dismissWindow = dismissWindow
            Task {
                await wifi.start()
            }
        }
    }
}

/// One of the app's menus in the bar. It opens below the bar as a popup.
struct BarMenu: View {

    let menu: DBusMenuItem

    let isAppMenu: Bool

    /// The title shown in place of the menu's own: the app's name from its
    /// desktop entry, for the app menu, which an app may title with its
    /// program's name.
    var title: String? = nil

    var body: some View {
        Menu {
            MenuItems(menu: menu)
        } label: {
            Text(title ?? menu.title)
                .fontWeight(isAppMenu ? .semibold : .regular)
                .lineLimit(1)
        }
        .disabled(!menu.isEnabled)
    }
}

/// The app a menu is read from: told which item is chosen, and when its
/// menus open and close.
struct MenuSource {

    let click: @MainActor (DBusMenuItem) -> Void

    let willOpen: @MainActor (DBusMenuItem) -> Void

    let didClose: @MainActor (DBusMenuItem) -> Void

    /// The menus as they are read now, which an open menu shows in place
    /// of the items it opened with.
    var current: @MainActor () -> [DBusMenuItem] = { [] }

    /// The focused app's menus.
    @MainActor
    static var appMenus: MenuSource {
        let menus = AppMenus.shared
        return MenuSource(click: menus.click, willOpen: menus.willOpen, didClose: menus.didClose) { menus.menus }
    }

    /// A menu as it is now, by its ID, or as it was when it isn't there.
    @MainActor
    func current(_ menu: DBusMenuItem) -> DBusMenuItem {
        func item(in menus: [DBusMenuItem]) -> DBusMenuItem? {
            for candidate in menus {
                if candidate.id == menu.id { return candidate }
                if let found = item(in: candidate.children) { return found }
            }
            return nil
        }
        return item(in: current()) ?? menu
    }
}

/// A menu's items: buttons, submenus and separators. Its content exists
/// only while the menu is open, so appearing tells the app it opened. An
/// app brings its items up to date as it's told, and answers with a
/// change: the items shown are the ones read last, not the ones the menu
/// opened with.
struct MenuItems: View {

    /// The menu as it was when it opened.
    let menu: DBusMenuItem

    var source: MenuSource = .appMenus

    // Each place menus are read from, so a change in any draws this again.
    @ObservedObject private var appMenus = AppMenus.shared
    @ObservedObject private var statusItems = StatusItems.shared
    @ObservedObject private var menuBarItems = MenuBarItems.shared

    var body: some View {
        ForEach(source.current(menu).children.filter(\.isVisible)) { item in
            if item.type == .separator {
                Divider()
            } else if item.isSubmenu {
                Menu {
                    MenuItems(menu: item, source: source)
                } label: {
                    MenuItemLabel(item: item)
                }
                .disabled(!item.isEnabled)
            } else {
                Button {
                    source.click(item)
                } label: {
                    MenuItemLabel(item: item)
                }
                .disabled(!item.isEnabled)
            }
        }
        .onAppear { source.willOpen(menu) }
        .onDisappear { source.didClose(menu) }
    }
}

/// An item's title, with its checkmark or radio mark and its shortcut.
struct MenuItemLabel: View {

    let item: DBusMenuItem

    var body: some View {
        HStack(spacing: 6) {
            if item.toggleType != nil {
                Text(mark)
                    .frame(width: 12)
            }
            Text(item.title)
                .lineLimit(1)
            Spacer(minLength: 16)
            if let shortcut = item.shortcut {
                Text(shortcut.glyphs)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mark: String {
        switch (item.toggleType, item.toggleState) {
        case (.checkmark?, .on): return "✓"
        case (.radio?, .on): return "•"
        case (_, .indeterminate): return "–"
        default: return ""
        }
    }
}

/// The app menu for an app that serves no menu of its own, as the plan
/// has it: About and Quit, built from its desktop entry.
struct DefaultAppMenu: View {

    let appName: String

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            Button("About \(appName)") {
                if let app = AppMenus.shared.appDescription {
                    AboutApp.shared.show(app)
                    openWindow(id: AboutApp.windowID)
                }
            }
            Divider()
            Button("Quit \(appName)") {
                FocusedApp.shared.closeFocusedApp()
            }
        } label: {
            Text(appName)
                .fontWeight(.semibold)
                .lineLimit(1)
        }
    }
}

/// The right side: status items, then the built-in views.
struct StatusArea: View {

    @ObservedObject var statusItems = StatusItems.shared

    @ObservedObject var menuBarItems = MenuBarItems.shared

    var body: some View {
        HStack(spacing: 14) {
            ForEach(menuBarItems.items) { item in
                MenuBarItemButton(item: item)
            }
            ForEach(statusItems.items) { item in
                StatusItemButton(item: item)
            }
            // Items with menus look like the rest of the bar's.
            .menuStyle(.borderlessButton)
            KeyboardStatus()
            NetworkStatus()
            BatteryStatus()
            ControlCenterStatus()
            NotificationStatus()
            Clock()
        }
    }
}

struct Clock: View {

    @ObservedObject var model = ClockModel.shared

    var body: some View {
        let clock = model.clock
        if clock.showsSeconds {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)) { context in
                text(context.date, clock)
            }
        } else {
            TimelineView(.everyMinute) { context in
                text(context.date, clock)
            }
        }
    }

    private func text(_ date: Date, _ clock: DesktopClock) -> some View {
        Text(clock.menuBarText(date))
            .monospacedDigit()
    }
}

/// How the clock is written, followed once for every screen's menu bar.
@MainActor
final class ClockModel: ObservableObject {

    static let shared = ClockModel()

    @Published private(set) var clock = DesktopClock()

    private init() {
        Task {
            for await clock in DesktopClock.follow() where clock != self.clock {
                self.clock = clock
            }
        }
    }
}

/// An app's status item, shown through the desktop's own interface: the
/// app's own drawing of it, as wide as it is, and its title. A click opens
/// its menu, if that's what a click on it does, and otherwise is the app's
/// to answer, with a window under the item or anything else; the app may
/// also ask for the menu to open.
struct MenuBarItemButton: View {

    let item: MenuBarItems.Item

    @ObservedObject var menuBarItems = MenuBarItems.shared

    /// Where the item is in the bar's window.
    @State private var frame = CGRect.zero

    var body: some View {
        Button {
            menuBarItems.click(item, button: .primary, frame: frame)
        } label: {
            label
        }
        .buttonStyle(.plain)
        .onSecondaryClick {
            menuBarItems.click(item, button: .secondary, frame: frame)
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            self.frame = frame
        }
        .menu(isPresented: isMenuOpen) {
            if let menu = menuBarItems.menus[item.id] {
                MenuItems(menu: menu, source: menuBarItems.source(for: item))
            }
        }
        .help(item.entry.item.toolTip)
    }

    private var isMenuOpen: Binding<Bool> {
        Binding {
            menuBarItems.openMenu == item.id
        } set: { isOpen in
            if isOpen {
                menuBarItems.openMenu = item.id
            } else if menuBarItems.openMenu == item.id {
                menuBarItems.openMenu = nil
            }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            if let data = item.image, let image = item.entry.item.image {
                Image(pngData: data, scale: image.scale)
                    .renderingMode(image.isTemplate ? .template : .original)
            }
            if !item.entry.item.title.isEmpty {
                Text(item.entry.item.title)
                    .lineLimit(1)
            }
        }
    }
}

/// Another app's status item: its icon, from the icon theme where it names
/// one that's there, or as the pixels it sends, and otherwise its name. A click opens its menu when the item is a menu,
/// as a Mac app's status item with a menu is, and activates it otherwise;
/// an item that isn't a menu but has one opens it as a context menu.
struct StatusItemButton: View {

    let item: StatusItem

    @ObservedObject var statusItems = StatusItems.shared

    @ObservedObject var icons = Icons.shared

    var body: some View {
        if let menu = statusItems.menus[item.id], item.itemIsMenu {
            Menu {
                MenuItems(menu: menu, source: statusItems.source(for: item))
            } label: {
                label
            }
            .help(item.toolTip ?? item.displayName)
        } else if let menu = statusItems.menus[item.id] {
            button
                .contextMenu {
                    MenuItems(menu: menu, source: statusItems.source(for: item))
                }
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            statusItems.activate(item)
        } label: {
            label
        }
        .buttonStyle(.plain)
        .help(item.toolTip ?? item.displayName)
    }

    /// The item's icon as pixels: the one for attention while it asks for
    /// it, if it has one.
    private var icon: StatusItem.Pixmap? {
        if item.status == .needsAttention, let attention = item.attentionIconPixmap {
            return attention
        }
        return item.iconPixmap
    }

    /// The icon the item names, from the icon theme or the item's own
    /// folder.
    private var themed: ThemedIcon? {
        icons.icon(named: item.iconName, size: StatusItem.iconHeight, folder: item.iconThemePath)
    }

    private var label: some View {
        HStack(spacing: 4) {
            if let themed {
                Image(pngData: themed.png, scale: themed.scale)
                    .renderingMode(themed.isSymbolic ? .template : .original)
            } else if let pixmap = icon {
                // Drawn as tall as the bar's symbols, whatever its size.
                Image(
                    pixels: Data(pixmap.premultipliedRGBA),
                    width: pixmap.width,
                    height: pixmap.height,
                    bytesPerRow: pixmap.width * 4,
                    scale: CGFloat(pixmap.height) / CGFloat(StatusItem.iconHeight)
                )
            } else {
                if item.status == .needsAttention {
                    Image(systemName: "exclamationmark.circle.fill")
                }
                Text(item.displayName)
                    .lineLimit(1)
            }
        }
        // A name is cut short; an icon is as wide as it is.
        .frame(maxWidth: themed == nil && icon == nil ? 120 : nil)
    }
}
