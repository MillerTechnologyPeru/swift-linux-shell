//
//  DockLayout.swift
//  CacaoShellKit
//

/// The dock's sizes: a panel just off the bottom of the screen with a row
/// of icons, which are smaller when there are too many for the screen.
public struct DockLayout: Equatable, Sendable {

    /// The namespace of the dock's settings.
    public static let namespace = "org.pureswift.cacao.dock"

    /// An icon's side when there's room.
    public static let largestIcon = 52.0

    /// The least an icon shrinks to. More icons than fit at it run off the
    /// panel's ends.
    public static let smallestIcon = 24.0

    /// Between the panel and the screen's edge, and at the least between
    /// its ends and the screen's sides.
    public static let margin = 6.0

    /// What's kept above the panel for an icon's name, and for an icon that
    /// bounces.
    public static let labelRoom = 36.0

    /// The divider before the trash.
    public static let dividerWidth = 1.0

    /// What the dock keeps windows out of: the panel at its tallest, and as
    /// much room above it as below.
    public static var exclusiveZone: Double {
        DockLayout(iconCount: 1, width: .infinity).panelHeight + margin * 2
    }

    /// The height of the dock's window.
    public static var windowHeight: Double {
        exclusiveZone + labelRoom
    }

    /// An icon's side, in points.
    public let iconSize: Double

    /// The sizes for a number of icons on a screen of a width. The divider
    /// is besides the icons.
    public init(iconCount: Int, width: Double) {
        let count = Double(max(iconCount, 1))
        let room = width - Self.margin * 2 - Self.dividerWidth
        // The padding and the gaps are parts of an icon.
        let parts = count + count * Self.spacingRatio + 2 * Self.paddingRatio
        iconSize = min(max((room / parts).rounded(.down), Self.smallestIcon), Self.largestIcon)
    }

    private static let spacingRatio = 0.2

    private static let paddingRatio = 0.22

    /// Between icons, and between them and the divider.
    public var spacing: Double { iconSize * Self.spacingRatio }

    /// Around the icons, at the panel's ends and top.
    public var padding: Double { iconSize * Self.paddingRatio }

    /// Under the icons, with the mark of an open app in the middle of it.
    public var bottomPadding: Double { padding + 2 }

    public var panelHeight: Double { padding + iconSize + bottomPadding }

    /// How high an icon bounces: within the room for names.
    public var bounceHeight: Double { iconSize * 0.6 }

    /// The radius of the panel's corners: a third of its height.
    public var cornerRadius: Double { panelHeight / 3 }

    /// From one icon to the next.
    public var slot: Double { iconSize + spacing }
}
