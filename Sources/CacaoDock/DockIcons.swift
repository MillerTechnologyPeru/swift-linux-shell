//
//  DockIcons.swift
//  CacaoDock
//
//  The dock's icons: an app's, a minimized window's picture, and the names
//  shown over them.
//

import CacaoDrawing
import CacaoSDL
import CacaoShellKit
import Foundation

extension EnvironmentValues {

    /// The dock's sizes, for its icons.
    var dockLayout: DockLayout {
        get { self[DockLayoutKey.self] }
        set { self[DockLayoutKey.self] = newValue }
    }
}

private struct DockLayoutKey: EnvironmentKey {

    static let defaultValue = DockLayout(iconCount: 1, width: .infinity)
}

/// An icon darkens while it's pressed.
struct DockButtonStyle: ButtonStyle {

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// What's drawn for something with no icon of its own: a symbol on a
/// rounded plate, the shape of most apps' icons.
struct PlateIcon: View {

    let systemName: String

    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2)
            .fill(LinearGradient(
                colors: [Color(white: 1), Color(white: 0.87)],
                startPoint: .top,
                endPoint: .bottom
            ))
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: size * 0.5))
                    .foregroundStyle(Color(white: 0.3))
            }
            // The room the theme's icons leave around theirs.
            .padding(size * 0.06)
            .frame(width: size, height: size)
    }
}

extension View {

    /// A name over an icon while the pointer is on it, as on the Mac.
    func dockLabel(_ title: String) -> some View {
        modifier(DockLabel(title: title))
    }
}

private struct DockLabel: ViewModifier {

    let title: String

    @State private var isHovered = false

    @Environment(\.dockLayout) private var layout

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .onHover { isHovered = $0 }
            .overlay(alignment: .top) {
                if isHovered, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(colorScheme == .dark ? Color(white: 0.2) : Color(white: 0.97))
                        }
                        // Clear of the panel.
                        .offset(y: -(layout.padding + 32))
                }
            }
            .zIndex(isHovered ? 1 : 0)
    }
}

/// A minimized window in the dock: its picture, as large as fits where an
/// icon would be.
struct MinimizedWindowIcon: View {

    let image: Image?

    @Environment(\.dockLayout) private var layout

    var body: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: layout.iconSize, height: layout.iconSize)
    }
}

struct LauncherIcon: View {

    let systemName: String

    /// The app's icon by its name in the icon theme, shown in place of the
    /// symbol.
    var iconName: String? = nil

    var isRunning = false

    /// The app's badge, progress and urgency.
    var state: LauncherEntryState? = nil

    /// The icon's ID for the dock's link to the compositor, when an app's
    /// windows minimize to it.
    var linkID: String? = nil

    /// One of the desktop's own drawings, shown in place of the symbol.
    var drawing: VectorDrawing? = nil

    @ObservedObject var icons = Icons.shared

    @Environment(\.dockLayout) private var layout

    /// The size icons are found in: one themes have that's no smaller than
    /// the dock's.
    private static let sourceSize = 64

    var body: some View {
        let size = CGFloat(layout.iconSize)
        picture(size: size)
            .frame(width: size, height: size)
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
                    RoundedRectangle(cornerRadius: size * 0.2)
                        .fill(Color.orange.opacity(0.5))
                }
            }
            .overlay(alignment: .bottom) {
                if let state, state.isProgressVisible {
                    ProgressView(value: state.progress)
                        .frame(width: size * 0.8)
                        .offset(y: -2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = state?.badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 4, y: -4)
                }
            }
            // Marks an open app, between its icon and the panel's edge.
            .overlay(alignment: .bottom) {
                if isRunning {
                    Circle()
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: 4, height: 4)
                        .offset(y: CGFloat(layout.bottomPadding + 4) / 2)
                }
            }
    }

    @ViewBuilder
    private func picture(size: CGFloat) -> some View {
        if let drawing {
            DrawingShape(drawing: drawing)
                .foregroundStyle(Color.primary.opacity(0.8))
        } else if let state, let pixels = state.iconPixelWidth {
            // What the app drew for its icon, such as a Mac app's dock tile
            // view, at the icon's size.
            Image(pngData: Data(state.icon), scale: CGFloat(pixels) / size)
        } else if let icon = icons.icon(named: iconName, size: Self.sourceSize) {
            Image(pngData: icon.png, scale: icon.scale * CGFloat(Self.sourceSize) / size)
        } else {
            PlateIcon(systemName: systemName, size: size)
        }
    }
}
