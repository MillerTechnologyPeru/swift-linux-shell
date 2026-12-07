//
//  AboutApp.swift
//  CacaoMenuBar
//
//  About, in the default app menu: for an app that serves no menu of its
//  own, what its desktop entry says about it.
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// An app as About describes it.
struct AppDescription: Equatable, Sendable {

    /// The app's Wayland `app_id`.
    var appID: String

    var name: String

    /// What the app is or does: its desktop entry's comment, else its
    /// generic name.
    var summary: String?

    /// The app's icon: a name in the icon theme, or a file's path.
    var icon: String?
}

/// The app the About window is showing.
@MainActor
final class AboutApp: ObservableObject {

    static let shared = AboutApp()

    static let windowID = "about-app"

    /// The app that had focus when About was chosen. The window is in a
    /// layer of its own, so focus may have left the app since.
    @Published private(set) var app: AppDescription?

    private init() {}

    func show(_ app: AppDescription) {
        self.app = app
    }
}

/// About an app: its name, what it is, and its ID.
struct AboutAppView: View {

    @ObservedObject var about = AboutApp.shared

    @ObservedObject var icons = Icons.shared

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 8) {
            if let icon = icons.icon(named: about.app?.icon, size: 64) {
                Image(pngData: icon.png, scale: icon.scale)
            } else {
                // An app with no icon in the theme.
                Image(systemName: "macwindow")
                    .font(.system(size: 48))
            }
            Text(about.app?.name ?? "")
                .font(.title)
                .lineLimit(1)
            if let summary = about.app?.summary {
                Text(summary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(about.app?.appID ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("OK") {
                dismissWindow()
            }
            .keyboardShortcut(.defaultAction)
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 320)
    }
}
