//
//  DockLayoutTests.swift
//  CacaoShellKit
//

import CacaoShellKit
import Testing

@Suite("Dock Layout Tests")
struct DockLayoutTests {

    /// The panel's width, as the dock lays it out.
    private func width(_ layout: DockLayout, iconCount: Int) -> Double {
        Double(iconCount) * layout.slot + DockLayout.dividerWidth + layout.padding * 2
    }

    @Test("A few icons are as large as they get")
    func roomy() {
        #expect(DockLayout(iconCount: 6, width: 1280).iconSize == DockLayout.largestIcon)
    }

    @Test("Icons shrink to fit the screen", arguments: [(30, 1280.0), (12, 640.0), (25, 1024.0)])
    func crowded(iconCount: Int, screen: Double) {
        let layout = DockLayout(iconCount: iconCount, width: screen)
        #expect(layout.iconSize < DockLayout.largestIcon)
        #expect(layout.iconSize >= DockLayout.smallestIcon)
        #expect(width(layout, iconCount: iconCount) <= screen - DockLayout.margin * 2)
        // As large as fits, give or take a point.
        #expect(width(layout, iconCount: iconCount) > screen - DockLayout.margin * 2 - Double(iconCount) * 2)
    }

    @Test("Icons have a least size, also before the screen's is known")
    func smallest() {
        #expect(DockLayout(iconCount: 200, width: 1280).iconSize == DockLayout.smallestIcon)
        #expect(DockLayout(iconCount: 5, width: 0).iconSize == DockLayout.smallestIcon)
    }

    @Test("The panel fits in what the dock keeps")
    func height() {
        let layout = DockLayout(iconCount: 1, width: 1280)
        #expect(layout.panelHeight + DockLayout.margin * 2 == DockLayout.exclusiveZone)
        #expect(DockLayout.windowHeight == DockLayout.exclusiveZone + DockLayout.labelRoom)
    }
}
