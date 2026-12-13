//
//  AppGrid.swift
//  CacaoDock
//
//  Every installed app, in a full-screen grid over everything: opened from
//  the dock's Apps icon or with Command-Space, which the window server
//  hands the dock. It opens on a search field, so it's both a launcher and
//  a search for apps. Its view is apart from its window, for tablet mode's
//  home screen.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The apps the grid shows, what's searched for, and which is picked.
@MainActor
final class AppGridModel: ObservableObject {

    static let shared = AppGridModel()

    /// What launchers list, by name.
    @Published private(set) var apps: [DesktopEntry]

    @Published var search = "" {
        didSet { selection = 0 }
    }

    /// The picked app's place in `found`, moved by the arrow keys.
    @Published var selection = 0

    private var observation: AppCatalog.Observation?

    private init() {
        apps = AppCatalog.shared.shown
        observation = AppCatalog.shared.observe { [weak self] in
            self?.apps = AppCatalog.shared.shown
        }
    }

    /// The apps the search finds, in order.
    var found: [DesktopEntry] {
        apps.filter { $0.matches(search: search) }
    }

    var selected: DesktopEntry? {
        let found = found
        return found.indices.contains(selection) ? found[selection] : nil
    }

    /// Moves the selection by some places, staying in the grid.
    func move(by offset: Int) {
        let count = found.count
        guard count > 0 else { return }
        selection = min(max(selection + offset, 0), count - 1)
    }

    /// Starts afresh, for the next time the grid opens.
    func reset() {
        search = ""
        selection = 0
    }
}

/// Opens and closes the grid's window, for the dock's icon and for
/// Command-Space.
@MainActor
final class AppGrid {

    static let shared = AppGrid()

    static let windowID = "apps"

    /// Set by the dock's view, which has the actions.
    var openWindow: OpenWindowAction?

    var dismissWindow: DismissWindowAction?

    private(set) var isOpen = false

    private init() {
        Task { await followShortcut() }
    }

    func toggle() {
        isOpen ? close() : open()
    }

    func open() {
        guard !isOpen else { return }
        AppGridModel.shared.reset()
        isOpen = true
        openWindow?(id: Self.windowID)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        dismissWindow?(id: Self.windowID)
    }

    /// Opens an app and closes the grid.
    func launch(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil) {
        Launchers.launch(entry, action: action)
        close()
    }

    /// Command-Space: the window server's `ActionRequested` signal with
    /// `show-apps`, which the dock answers by opening or closing the grid.
    private func followShortcut() async {
        do {
            let connection = try await DBusConnection.connect(to: .session)
            guard try await connection.nameHasOwner(ShellDBus.windowServerName) else { return }
            let owner = try await connection.getNameOwner(ShellDBus.windowServerName)
            let actions = try await connection.signals(
                interface: ShellDBus.windowServerInterface,
                member: WindowServerActions.actionRequested,
                sender: owner
            )
            for await message in actions {
                guard case let .string(name)? = message.arguments.first,
                      WindowServerActions.Action(rawValue: name) == .showApps
                else { continue }
                toggle()
            }
            // Kept for as long as it's followed.
            _ = connection
        } catch {
            print("[CacaoDock] Command-Space won't open the apps: \(error)")
        }
    }
}

/// The grid's window: the grid on the bar's background, closed by Escape
/// or a click away from the apps.
struct AppGridWindow: View {

    var body: some View {
        AppGridView { entry, action in
            AppGrid.shared.launch(entry, action: action)
        } close: {
            AppGrid.shared.close()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BarBackground())
        .onDisappear {
            // Closed by the compositor or the session, not by the grid.
            AppGrid.shared.windowClosed()
        }
    }
}

extension AppGrid {

    /// The window went without the grid closing it.
    func windowClosed() {
        isOpen = false
    }
}

/// The search field over every app, in a grid that scrolls: typing
/// filters, the arrows move the selection, Return opens it, Escape closes.
struct AppGridView: View {

    /// Opens an app, or one of its actions.
    let open: (DesktopEntry, DesktopEntry.Action?) -> Void

    let close: () -> Void

    @ObservedObject var model = AppGridModel.shared

    @ObservedObject var icons = Icons.shared

    @ObservedObject var kept = KeptLaunchers.shared

    @FocusState private var isSearching: Bool

    /// The grid's width, for how many apps fit across: what the up and
    /// down arrows move by.
    @State private var width: CGFloat = 0

    static let cellWidth: CGFloat = 112

    static let spacing: CGFloat = 16

    static let iconSize: CGFloat = 64

    private var columns: Int {
        max(Int((width + Self.spacing) / (Self.cellWidth + Self.spacing)), 1)
    }

    var body: some View {
        VStack(spacing: 24) {
            TextField("Search", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .focused($isSearching)
                .onSubmit {
                    if let entry = model.selected { open(entry, nil) }
                }
                // The field has the keyboard, so it's asked first: the
                // arrows pick an app rather than move the cursor.
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .escape]) { press in
                    switch press.key {
                    case .escape: close()
                    case .leftArrow: model.move(by: -1)
                    case .rightArrow: model.move(by: 1)
                    case .upArrow: model.move(by: -columns)
                    case .downArrow: model.move(by: columns)
                    default: return .ignored
                    }
                    return .handled
                }
            let found = model.found
            if found.isEmpty {
                Spacer()
                Text(model.apps.isEmpty ? "No Apps" : "No Results")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: Self.cellWidth, maximum: Self.cellWidth), spacing: Self.spacing)],
                        spacing: 24
                    ) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, entry in
                            cell(entry, isSelected: index == model.selection)
                        }
                    }
                    .padding(.horizontal, 48)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width - 96 } action: { width = $0 }
                }
            }
        }
        .padding(.top, 48)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A click away from the apps closes the grid.
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .onAppear { isSearching = true }
    }

    private func cell(_ entry: DesktopEntry, isSelected: Bool) -> some View {
        Button {
            open(entry, nil)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let icon = icons.icon(named: entry.icon, size: Int(Self.iconSize)) {
                        Image(pngData: icon.png, scale: icon.scale)
                    } else {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 44))
                    }
                }
                .frame(width: Self.iconSize, height: Self.iconSize)
                Text(entry.name)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: Self.cellWidth)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.25))
                }
            }
        }
        .buttonStyle(.plain)
        .help(entry.comment ?? entry.name)
        .contextMenu {
            Button("Open") { open(entry, nil) }
            if !entry.actions.isEmpty {
                Divider()
                ForEach(entry.actions, id: \.id) { action in
                    Button(action.name) { open(entry, action) }
                }
            }
            Divider()
            if kept.contains(entry) {
                Button("Remove from Dock") { kept.remove(entry) }
            } else {
                Button("Keep in Dock") { kept.keep(entry) }
            }
        }
    }
}
