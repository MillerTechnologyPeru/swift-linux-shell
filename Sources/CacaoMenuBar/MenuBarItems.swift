//
//  MenuBarItems.swift
//  CacaoMenuBar
//

import CacaoDBusMenu
import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The status items apps show through the desktop's own interface: each
/// app draws its item itself, as wide as it needs, and is told where the
/// item is when it's clicked, so a window of its own can open under it.
/// See `MenuBarItemInterface` in Cacao.
///
/// Apps for other desktops show theirs through StatusNotifierItem: see
/// `StatusItems`. Without a session bus there are none.
@MainActor
final class MenuBarItems: ObservableObject {

    static let shared = MenuBarItems()

    /// An item, with its drawing ready to show.
    struct Item: Identifiable, Equatable {

        let entry: MenuBarItemHost.Entry

        /// The item's picture, as a PNG.
        let image: Data?

        var id: MenuBarItemHost.Entry.ID { entry.id }
    }

    /// The items to show: every registered item that's visible.
    @Published private(set) var items = [Item]()

    /// The items' menus, by item, as read.
    @Published private(set) var menus = [Item.ID: DBusMenuItem]()

    /// The item whose menu is open in the bar.
    @Published var openMenu: Item.ID?

    /// An item whose app asked for its menu before the menu was read, and
    /// until when it's worth opening.
    private var awaitedMenu: (id: Item.ID, until: Date)?

    /// How long an app's request for a menu waits for the menu to be read.
    private static let menuWait: TimeInterval = 2

    private var host: MenuBarItemHost?

    private var connection: DBusConnection?

    /// A reader for each item with a menu, and where it reads.
    private var readers = [Item.ID: (path: DBusObjectPath, reader: DBusMenuReader, following: Task<Void, Never>)]()

    private init() {
        Task { await run() }
    }

    // MARK: Clicks

    /// A click on an item, whose rectangle in the bar's window is `frame`:
    /// opens the item's menu, if a click does, or tells its app, with where
    /// the item is on the screen.
    func click(_ item: Item, button: MenuBarItemClick.Button, frame: CGRect) {
        if item.entry.item.opensMenu, menus[item.id] != nil {
            openMenu = item.id
            return
        }
        guard let host else { return }
        // The bar is along the top of its screen, from its left edge.
        let click = MenuBarItemClick(button: button, frame: .init(
            x: Int32(frame.minX.rounded()), y: Int32(frame.minY.rounded()),
            width: Int32(frame.width.rounded()), height: Int32(frame.height.rounded())
        ))
        Task { await host.click(item.id, click) }
    }

    // MARK: Menus

    /// An item's menu as its app serves it: told which item is chosen,
    /// and when the menu and its submenus open and close.
    func source(for item: Item) -> MenuSource {
        let id = item.id
        return MenuSource { [weak self] menuItem in
            guard let reader = self?.readers[id]?.reader else { return }
            Task {
                do {
                    try await reader.click(menuItem.id)
                } catch {
                    print("[CacaoMenuBar] \(menuItem.title) wasn't chosen: \(error)")
                }
            }
        } willOpen: { [weak self] menu in
            guard let reader = self?.readers[id]?.reader else { return }
            Task {
                _ = try? await reader.aboutToShow(menu.id)
                try? await reader.opened(menu.id)
            }
        } didClose: { [weak self] menu in
            guard let reader = self?.readers[id]?.reader else { return }
            Task { try? await reader.closed(menu.id) }
        } current: { [weak self] in
            self?.menus[id].map { [$0] } ?? []
        }
    }

    /// Reads the menus of items that have one, and stops reading the rest.
    private func followMenus() {
        guard let connection else { return }
        let wanted = Dictionary(items.compactMap { item in item.entry.item.menu.map { (item.id, (item, $0)) } }) { first, _ in first }
        for (id, following) in readers where wanted[id]?.1 != following.path {
            following.following.cancel()
            readers[id] = nil
            menus[id] = nil
            Task { await following.reader.stop() }
        }
        for (id, (item, path)) in wanted where readers[id] == nil {
            let reader = DBusMenuReader(connection: connection, service: item.entry.owner, path: path)
            let following = Task { [weak self] in
                do {
                    try await reader.start()
                } catch {
                    print("[CacaoMenuBar] Couldn't read the menu of \(item.entry.item.identifier): \(error)")
                    return
                }
                guard !Task.isCancelled else { return }
                self?.menus[id] = await reader.menu
                self?.openAwaitedMenu(of: id)
                for await menu in reader.changes {
                    guard !Task.isCancelled else { break }
                    self?.menus[id] = menu
                }
            }
            readers[id] = (path, reader, following)
        }
    }

    /// Opens an item's menu because its app asked, now or once it's read.
    private func openMenu(requestedBy id: Item.ID) {
        if menus[id] != nil {
            openMenu = id
        } else {
            awaitedMenu = (id, Date().addingTimeInterval(Self.menuWait))
        }
    }

    private func openAwaitedMenu(of id: Item.ID) {
        guard let awaited = awaitedMenu, awaited.id == id else { return }
        awaitedMenu = nil
        if awaited.until > Date() { openMenu = id }
    }

    // MARK: Items

    private func show(_ entries: [MenuBarItemHost.Entry]) {
        items = entries.filter(\.item.isVisible).map { entry in
            // The picture an item had stays the same data, so it isn't
            // decoded again each time another item changes.
            if let old = items.first(where: { $0.id == entry.id }), old.entry.item.image == entry.item.image {
                return Item(entry: entry, image: old.image)
            }
            return Item(entry: entry, image: entry.item.image.map { Data($0.png) })
        }
        if let openMenu, !items.contains(where: { $0.id == openMenu }) {
            self.openMenu = nil
        }
        followMenus()
    }

    private func run() async {
        do {
            let connection = try await DBusConnection.connect(to: .session)
            self.connection = connection
            let host = MenuBarItemHost(connection: connection)
            try await host.start()
            self.host = host
            Task { [weak self] in
                for await id in host.menuRequests {
                    self?.openMenu(requestedBy: id)
                }
            }
            for await entries in host.changes {
                show(entries)
            }
        } catch {
            print("[CacaoMenuBar] Apps' own status items aren't available: \(error)")
        }
    }
}
