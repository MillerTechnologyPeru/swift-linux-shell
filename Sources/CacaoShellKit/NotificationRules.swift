//
//  NotificationRules.swift
//  CacaoShellKit
//

/// What the settings let apps' notifications do: show a banner, make a
/// sound, be on the lock screen. An app is named by its desktop entry's ID,
/// or its name where it has none.
public struct NotificationRules: Equatable, Sendable {

    /// The namespaces the rules are in, to follow.
    public static let namespaces = ["org.gnome.desktop.notifications", "org.pureswift.cacao.notifications"]

    private let options: DesktopOptions

    public init(_ options: DesktopOptions = DesktopOptions()) {
        self.options = options
    }

    /// Whether no app's banners are shown: Do Not Disturb.
    public var doNotDisturb: Bool {
        !options[.showsBanners]
    }

    /// Whether an app's notifications are shown at all.
    public func allows(_ app: String) -> Bool {
        !options[.appsWithoutNotifications].contains(app)
    }

    public func showsBanner(_ app: String) -> Bool {
        allows(app) && !doNotDisturb && !options[.appsWithoutBanners].contains(app)
    }

    /// One that isn't to disturb makes no sound either.
    public func makesSound(_ app: String) -> Bool {
        allows(app) && !doNotDisturb && !options[.appsWithoutSounds].contains(app)
    }

    public func showsOnLockScreen(_ app: String) -> Bool {
        allows(app) && options[.notifiesOnLockScreen] && !options[.appsOffLockScreen].contains(app)
    }

    /// Whether what it says is on the lock screen too, in place of only
    /// which app it's from.
    public func showsDetailsOnLockScreen(_ app: String) -> Bool {
        showsOnLockScreen(app) && options[.appsWithLockScreenDetails].contains(app)
    }
}
