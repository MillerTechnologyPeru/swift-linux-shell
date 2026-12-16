//
//  ScreenshotOverlay.swift
//  CacaoScreenshot
//
//  Where the user chooses what to take: a layer over the main screen, clear
//  but for what's chosen. An area is dragged out, with the rest dimmed; a
//  window is clicked, lit as the pointer passes over it; Space goes from
//  one to the other, and Escape gives up. With the toolbar, as for
//  Shift-Command-5, the whole screen can be chosen too, with where the
//  screenshot goes, whether the pointer is in it and a timer.
//
//  The overlay takes nothing itself. It closes with the choice, and the
//  screenshot is taken once it's gone: the program goes on after the app's
//  last window closes.
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// What the user chose.
enum OverlayChoice: Sendable {
    case cancel
    case screen
    /// A rectangle of the main screen, in its points from its top left.
    case area(CGRect)
    case window(ScreenCapture.Window)
}

/// The overlay's state, from the moment it opens until it closes with a
/// choice.
@MainActor
final class OverlayModel: ObservableObject {

    /// Set before the app runs.
    static var shared = OverlayModel()

    /// What's being chosen.
    @Published var mode: ScreenshotMode = .area

    /// Whether the toolbar shows, for Shift-Command-5.
    @Published var showsToolbar = false

    @Published var copiesToClipboard = false

    @Published var showsPointer = false

    /// Seconds to wait once the choice is made.
    @Published var delay = 0

    /// The area dragged out, in the view's points, while it's dragged and
    /// after.
    @Published var selection: CGRect?

    /// The window under the pointer, in window mode.
    @Published var hoveredWindow: ScreenCapture.Window?

    /// The main screen, in the layout: the view's top left is its top left.
    var screen = ScreenCapture.Frame(x: 0, y: 0, width: 0, height: 0)

    /// The windows showing, frontmost first, in the layout.
    var windows: [ScreenCapture.Window] = []

    /// The choice, once it's made: nothing, when the overlay closed
    /// without one.
    private(set) var currentChoiceMade: OverlayChoice = .cancel

    /// The frontmost window at a point of the view.
    func window(at point: CGPoint) -> ScreenCapture.Window? {
        let x = Int(point.x.rounded(.down)) + screen.x
        let y = Int(point.y.rounded(.down)) + screen.y
        return windows.first { $0.frame.contains(x: x, y: y) }
    }

    /// Space: from an area to a window, and back.
    func toggleWindowMode() {
        switch mode {
        case .area:
            mode = .window
            selection = nil
        case .window:
            mode = .area
            hoveredWindow = nil
        case .screen, .color:
            break
        }
    }

    /// Whether Capture has what it needs.
    var canCapture: Bool {
        switch mode {
        case .screen: true
        case .area: selection.map { $0.width >= 1 && $0.height >= 1 } ?? false
        case .window: hoveredWindow != nil
        case .color: false
        }
    }

    /// The choice for what's chosen now.
    var currentChoice: OverlayChoice {
        switch mode {
        case .screen: .screen
        case .area: selection.map(OverlayChoice.area) ?? .cancel
        case .window: hoveredWindow.map(OverlayChoice.window) ?? .cancel
        case .color: .cancel
        }
    }

    func choose(_ choice: OverlayChoice) {
        currentChoiceMade = choice
    }
}

/// The overlay as an app: one window, in the overlay layer of the main
/// screen, which takes the keyboard while it's open.
struct ScreenshotOverlayApp: App {

    init() {
        SDLHost.appIdentifier = "org.pureswift.Cacao.Screenshot"
        SDLHost.exportsMenus = false
    }

    var body: some Scene {
        WindowGroup("Screenshot") {
            ScreenshotOverlayView()
        }
        .defaultSize(width: 1280, height: 720)
        .windowLayer(
            .overlay,
            edges: .all,
            exclusiveZone: -1,
            keyboardInteractivity: .exclusive,
            namespace: "cacao-screenshot",
            screens: .one,
            isOpaque: false
        )
    }
}

struct ScreenshotOverlayView: View {

    @ObservedObject var model = OverlayModel.shared

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                // Clear, but for taking the pointer everywhere.
                Color.black.opacity(model.mode == .screen ? 0.15 : 0.001)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                if model.mode == .area, let selection = model.selection?.standardized {
                    AreaSelection(selection: selection, size: geometry.size)
                }
                if model.mode == .window, let window = model.hoveredWindow {
                    WindowHighlight(frame: CGRect(
                        x: CGFloat(window.frame.x - model.screen.x),
                        y: CGFloat(window.frame.y - model.screen.y),
                        width: CGFloat(window.frame.width),
                        height: CGFloat(window.frame.height)
                    ))
                }
                if model.showsToolbar {
                    ScreenshotToolbar(model: model, finish: finish)
                        .position(x: geometry.size.width / 2, y: geometry.size.height - 72)
                }
                ShortcutKeys(model: model, finish: finish)
            }
            .contentShape(Rectangle())
            .gesture(drag)
            .onContinuousHover { phase in
                guard model.mode == .window else { return }
                switch phase {
                case let .active(point):
                    let window = model.window(at: point)
                    if window != model.hoveredWindow {
                        model.hoveredWindow = window
                    }
                case .ended:
                    model.hoveredWindow = nil
                // Cacao built as a library of its own may come to have more.
                @unknown default:
                    break
                }
            }
            .pointerStyle(model.mode == .area || model.mode == .color ? .rectSelection : .default)
        }
    }

    /// Dragging out an area, or clicking a window.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard model.mode == .area else { return }
                model.selection = CGRect(
                    x: value.startLocation.x,
                    y: value.startLocation.y,
                    width: value.location.x - value.startLocation.x,
                    height: value.location.y - value.startLocation.y
                )
            }
            .onEnded { value in
                switch model.mode {
                case .area:
                    // Without the toolbar, letting go takes it; a click
                    // that drags out nothing does nothing.
                    guard !model.showsToolbar else { return }
                    if model.canCapture {
                        finish(model.currentChoice)
                    } else {
                        model.selection = nil
                    }
                case .window:
                    if let window = model.window(at: value.location) {
                        finish(.window(window))
                    }
                case .color:
                    // The pixel clicked.
                    finish(.area(CGRect(origin: value.location, size: .zero)))
                case .screen:
                    break
                }
            }
    }

    private func finish(_ choice: OverlayChoice) {
        model.choose(choice)
        dismissWindow()
    }
}

/// The area dragged out, clear, with the rest of the screen dimmed, its
/// edge, and its size in points.
private struct AreaSelection: View {

    let selection: CGRect

    let size: CGSize

    var body: some View {
        let dim = Color.black.opacity(0.35)
        ZStack(alignment: .topLeading) {
            // Above, below, then either side.
            dim.frame(width: size.width, height: max(0, selection.minY))
            dim.frame(width: size.width, height: max(0, size.height - selection.maxY))
                .offset(x: 0, y: selection.maxY)
            dim.frame(width: max(0, selection.minX), height: selection.height)
                .offset(x: 0, y: selection.minY)
            dim.frame(width: max(0, size.width - selection.maxX), height: selection.height)
                .offset(x: selection.maxX, y: selection.minY)
            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1)
                .frame(width: selection.width, height: selection.height)
                .offset(x: selection.minX, y: selection.minY)
            Text("\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                .offset(x: selection.maxX + 6, y: selection.maxY + 6)
        }
    }
}

/// The window the pointer is over, lit.
private struct WindowHighlight: View {

    let frame: CGRect

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.accentColor.opacity(0.3))
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// Escape gives up and Space goes between an area and a window, wherever
/// the keyboard is.
private struct ShortcutKeys: View {

    @ObservedObject var model: OverlayModel

    let finish: (OverlayChoice) -> Void

    var body: some View {
        ZStack {
            Button("Cancel") { finish(.cancel) }
                .keyboardShortcut(.cancelAction)
            Button("Window or Area") { model.toggleWindowMode() }
                .keyboardShortcut(.space, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
    }
}

/// What to take, where it goes and when, along the bottom of the screen.
private struct ScreenshotToolbar: View {

    @ObservedObject var model: OverlayModel

    let finish: (OverlayChoice) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Picker("Take", selection: $model.mode) {
                Text("Screen").tag(ScreenshotMode.screen)
                Text("Window").tag(ScreenshotMode.window)
                Text("Area").tag(ScreenshotMode.area)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            Divider()
                .frame(height: 20)
            Picker("Save to", selection: $model.copiesToClipboard) {
                Text("Save to Screenshots").tag(false)
                Text("Copy to Clipboard").tag(true)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 200)
            Picker("Timer", selection: $model.delay) {
                Text("No Timer").tag(0)
                Text("5 Seconds").tag(5)
                Text("10 Seconds").tag(10)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 110)
            Toggle("Show Pointer", isOn: $model.showsPointer)
                .toggleStyle(.checkbox)
            Divider()
                .frame(height: 20)
            Button("Capture") { finish(model.currentChoice) }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canCapture)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: model.mode) { _, _ in
            model.selection = nil
            model.hoveredWindow = nil
        }
    }
}
