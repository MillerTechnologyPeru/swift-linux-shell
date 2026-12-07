//
//  KeyboardStatus.swift
//  CacaoMenuBar
//
//  The menu bar's keyboard view: the layout typed in, and a menu to choose
//  another, from the window server on the session bus.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The keyboard's layouts and the one typed in, as the window server says.
///
/// Under another compositor, or while the layout is the session's, there
/// are no layouts and the view is empty.
@MainActor
final class KeyboardLayouts: ObservableObject {

    static let shared = KeyboardLayouts()

    @Published private(set) var selection = KeyboardLayoutSelection()

    private var connection: DBusConnection?

    private init() {
        Task { await run() }
    }

    /// Types in another layout.
    func select(_ index: Int) {
        guard let connection, index != selection.index else { return }
        Task {
            do {
                try await connection.callMethod(
                    destination: ShellDBus.windowServerName,
                    path: ShellDBus.windowServerPath,
                    interface: ShellDBus.windowServerInterface,
                    method: KeyboardLayoutSelection.selectKeyboardLayout,
                    arguments: [.uint32(UInt32(index))]
                )
            } catch {
                print("[CacaoMenuBar] The window server didn't change the keyboard layout: \(error)")
            }
        }
    }

    private func run() async {
        do {
            let connection = try await DBusConnection.connect(to: .session)
            self.connection = connection
            // Heard from before asking, so no change is missed in between.
            let changes = try await connection.signals(
                interface: ShellDBus.windowServerInterface,
                member: KeyboardLayoutSelection.keyboardLayoutsChanged,
                path: ShellDBus.windowServerPath
            )
            // The window server may still be taking its name.
            for attempt in 0..<5 {
                if attempt > 0 {
                    try await Task.sleep(for: .seconds(1))
                }
                guard try await connection.nameHasOwner(ShellDBus.windowServerName) else { continue }
                let reply = try await connection.callMethod(
                    destination: ShellDBus.windowServerName,
                    path: ShellDBus.windowServerPath,
                    interface: ShellDBus.windowServerInterface,
                    method: KeyboardLayoutSelection.getKeyboardLayouts
                )
                if let selection = KeyboardLayoutSelection(arguments: reply) {
                    self.selection = selection
                }
                break
            }
            for await message in changes {
                if let selection = KeyboardLayoutSelection(arguments: message.arguments) {
                    self.selection = selection
                }
            }
        } catch {
            print("[CacaoMenuBar] The keyboard's layouts can't be followed: \(error)")
        }
    }
}

/// The layout typed in, as a few letters, with a menu of the layouts. With
/// one layout, or the session's, it shows nothing.
struct KeyboardStatus: View {

    @ObservedObject var keyboard = KeyboardLayouts.shared

    var body: some View {
        let selection = keyboard.selection
        if selection.hasChoice, let current = selection.current {
            Menu {
                ForEach(Array(selection.layouts.enumerated()), id: \.offset) { index, layout in
                    Button((index == selection.index ? "✓ " : "    ") + layout.title) {
                        keyboard.select(index)
                    }
                }
            } label: {
                Text(current.shortTitle)
            }
            .menuStyle(.borderlessButton)
        }
    }
}
