//
//  DockMenus.swift
//  CacaoDock
//
//  Apps' own dock menus: the `com.canonical.dbusmenu` object an app names
//  as its launcher entry's quicklist, shown in its icon's menu.
//

import CacaoDBusMenu
import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// An app's dock menu as it is now, and where it's read from.
struct DockMenu {

    let address: LauncherMenuAddress

    let root: DBusMenuItem

    /// Whether there's nothing in it to show.
    var isEmpty: Bool {
        !root.children.contains(where: \.isVisible)
    }
}

/// Reads the dock menu of every app that names one, and keeps each up to
/// date while its app is on the bus.
@MainActor
final class DockMenus: ObservableObject {

    static let shared = DockMenus()

    /// Each menu that could be read, by where it's served.
    @Published private(set) var menus = [LauncherMenuAddress: DBusMenuItem]()

    private var readers = [LauncherMenuAddress: DBusMenuReader]()

    private var following = [LauncherMenuAddress: Task<Void, Never>]()

    private init() { }

    /// The dock menu of the app a launcher entry is for.
    func menu(for state: LauncherEntryState?) -> DockMenu? {
        guard let address = state?.menuAddress, let root = menus[address] else { return nil }
        return DockMenu(address: address, root: root)
    }

    /// Takes the apps' launcher entries after a change: reads the menus
    /// newly named, and lets go of the ones that are gone.
    func follow(_ entries: [String: LauncherEntryState], on connection: DBusConnection) {
        let wanted = Set(entries.values.compactMap(\.menuAddress))
        for address in Array(following.keys) where !wanted.contains(address) {
            following.removeValue(forKey: address)?.cancel()
            menus[address] = nil
            if let reader = readers.removeValue(forKey: address) {
                Task { await reader.stop() }
            }
        }
        for address in wanted where following[address] == nil {
            guard let service = DBusBusName(rawValue: address.service) else { continue }
            following[address] = Task { [weak self] in
                let reader = DBusMenuReader(connection: connection, service: service, path: address.path)
                do {
                    try await reader.start()
                } catch {
                    print("[CacaoDock] Couldn't read the dock menu at \(address.service)\(address.path.rawValue): \(error)")
                    // The app's next update tries again.
                    if !Task.isCancelled {
                        self?.following[address] = nil
                    }
                    return
                }
                guard !Task.isCancelled, let self else {
                    await reader.stop()
                    return
                }
                self.readers[address] = reader
                self.menus[address] = await reader.menu
                for await menu in reader.changes {
                    guard !Task.isCancelled else { break }
                    self.menus[address] = menu
                }
            }
        }
    }

    // MARK: Menus

    /// Sends the app a click on an item, as when it's chosen from the menu.
    func click(_ item: DBusMenuItem, at address: LauncherMenuAddress) {
        guard let reader = readers[address] else { return }
        Task {
            do {
                try await reader.click(item.id)
            } catch {
                print("[CacaoDock] \(item.title) wasn't chosen: \(error)")
            }
        }
    }

    /// Tells the app a menu is opening, so it can bring its items up to
    /// date.
    func willOpen(_ menu: DBusMenuItem, at address: LauncherMenuAddress) {
        guard let reader = readers[address] else { return }
        Task {
            _ = try? await reader.aboutToShow(menu.id)
            try? await reader.opened(menu.id)
        }
    }

    /// Tells the app a menu closed.
    func didClose(_ menu: DBusMenuItem, at address: LauncherMenuAddress) {
        guard let reader = readers[address] else { return }
        Task { try? await reader.closed(menu.id) }
    }
}

/// A dock menu's items: buttons, submenus and separators. Its content
/// exists only while the menu is open, so appearing tells the app it
/// opened.
struct DockMenuItems: View {

    let menu: DBusMenuItem

    let address: LauncherMenuAddress

    var body: some View {
        ForEach(menu.children.filter(\.isVisible)) { item in
            if item.type == .separator {
                Divider()
            } else if item.isSubmenu {
                Menu {
                    DockMenuItems(menu: item, address: address)
                } label: {
                    Text(title(of: item))
                }
                .disabled(!item.isEnabled)
            } else {
                Button(title(of: item)) {
                    DockMenus.shared.click(item, at: address)
                }
                .disabled(!item.isEnabled)
            }
        }
        .onAppear { DockMenus.shared.willOpen(menu, at: address) }
        .onDisappear { DockMenus.shared.didClose(menu, at: address) }
    }

    /// An item's title, with its checkmark or radio mark when it's on.
    private func title(of item: DBusMenuItem) -> String {
        switch (item.toggleType, item.toggleState) {
        case (.checkmark?, .on): return "✓ " + item.title
        case (.radio?, .on): return "• " + item.title
        default: return item.title
        }
    }
}
