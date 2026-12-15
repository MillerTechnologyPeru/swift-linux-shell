//
//  LaunchingApps.swift
//  CacaoDock
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// The apps being started from the dock or the grid, whose icons bounce
/// until they have a window. With the desktop's effects off none do.
@MainActor
final class LaunchingApps: ObservableObject {

    static let shared = LaunchingApps()

    /// Each app's bounce, by its desktop file ID.
    @Published private(set) var bounces = [String: DockBounce]()

    private init() {}

    func started(_ entry: DesktopEntry) {
        guard Effects.shared.isOn, bounces[entry.id] == nil else { return }
        let bounce = DockBounce(start: Self.now)
        bounces[entry.id] = bounce
        remove(entry.id, at: bounce.end)
    }

    /// The app has a window, or runs without one.
    func opened(_ id: String) {
        guard var bounce = bounces[id] else { return }
        let end = bounce.end
        bounce.stop(at: Self.now)
        guard bounce.end != end else { return }
        bounces[id] = bounce
        remove(id, at: bounce.end)
    }

    private func remove(_ id: String, at end: Double) {
        Task {
            try? await Task.sleep(for: .seconds(max(end - Self.now, 0)))
            // Not one that began, or was cut short, since.
            if bounces[id]?.end == end {
                bounces[id] = nil
            }
        }
    }

    private static var now: Double { Date().timeIntervalSinceReferenceDate }
}

extension View {

    /// Has an icon bounce, or rest with none.
    func bouncing(_ bounce: DockBounce?, height: CGFloat) -> some View {
        TimelineView(.animation(paused: bounce == nil)) { context in
            offset(y: -height * CGFloat(bounce?.height(at: context.date.timeIntervalSinceReferenceDate) ?? 0))
        }
    }
}
