//
//  ShellDBus.swift
//  CacaoShellKit
//

import DBus

/// The D-Bus names the shell processes and apps meet at. All but the
/// settings service's are existing interfaces, so apps written for other
/// desktops work unchanged.
public enum ShellDBus {

    // MARK: Menus

    /// An app's menus, read by the menu bar.
    public static let dbusMenuInterface = DBusInterface(rawValue: "com.canonical.dbusmenu")!

    /// The registry of X11 windows' menus. The menu bar owns it, because
    /// apps such as Qt's and Perry's take an owner as the sign that a global
    /// menu bar shows their menus, and hide their own.
    public static let appMenuRegistrarName = DBusBusName(rawValue: "com.canonical.AppMenu.Registrar")!
    public static let appMenuRegistrarInterface = DBusInterface(rawValue: "com.canonical.AppMenu.Registrar")!
    public static let appMenuRegistrarPath = DBusObjectPath(rawValue: "/com/canonical/AppMenu/Registrar")!

    // MARK: Status items

    /// The watcher the menu bar hosts, which status items register with.
    public static let statusNotifierWatcherName = DBusBusName(rawValue: "org.kde.StatusNotifierWatcher")!
    public static let statusNotifierWatcherInterface = DBusInterface(rawValue: "org.kde.StatusNotifierWatcher")!
    public static let statusNotifierWatcherPath = DBusObjectPath(rawValue: "/StatusNotifierWatcher")!

    /// A status item, shown at the right of the menu bar.
    public static let statusNotifierItemInterface = DBusInterface(rawValue: "org.kde.StatusNotifierItem")!

    // MARK: Dock

    /// Badges, progress, urgency and dock menus for launchers. Apps emit its
    /// `Update` signal and the dock listens.
    public static let launcherEntryInterface = DBusInterface(rawValue: "com.canonical.Unity.LauncherEntry")!

    /// What an app serves to be brought forward: the dock calls its
    /// `Activate` for a running app that has no window.
    public static let applicationInterface = DBusInterface(rawValue: "org.freedesktop.Application")!

    // MARK: Notifications

    public static let notificationsName = DBusBusName(rawValue: "org.freedesktop.Notifications")!
    public static let notificationsInterface = DBusInterface(rawValue: "org.freedesktop.Notifications")!
    public static let notificationsPath = DBusObjectPath(rawValue: "/org/freedesktop/Notifications")!

    // MARK: Portal

    /// The name the settings service owns as the desktop's portal backend.
    /// xdg-desktop-portal finds it through `Data/cacao.portal`.
    public static let portalBackendName = DBusBusName(rawValue: "org.freedesktop.impl.portal.desktop.cacao")!

    /// The path every portal backend serves.
    public static let portalPath = DBusObjectPath(rawValue: "/org/freedesktop/portal/desktop")!

    /// The interface the backend implements for settings.
    public static let portalSettingsBackendInterface = DBusInterface(rawValue: "org.freedesktop.impl.portal.Settings")!

    /// The interface apps call on xdg-desktop-portal, which forwards to the
    /// backend.
    public static let portalSettingsInterface = DBusInterface(rawValue: "org.freedesktop.portal.Settings")!
    public static let portalName = DBusBusName(rawValue: "org.freedesktop.portal.Desktop")!

    // MARK: Settings service

    /// The settings service's own interface, for the shell to change values.
    /// Apps read settings through the portal, never through this.
    public static let settingsName = DBusBusName(rawValue: "org.pureswift.Cacao.Settings")!
    public static let settingsInterface = DBusInterface(rawValue: "org.pureswift.Cacao.Settings1")!
    public static let settingsPath = DBusObjectPath(rawValue: "/org/pureswift/Cacao/Settings")!

    // MARK: Window server

    /// The compositor's own interface, which tells the shell which window
    /// has focus and where its menus are. See `FocusedWindow`.
    public static let windowServerName = DBusBusName(rawValue: "org.pureswift.Cacao.WindowServer")!
    public static let windowServerInterface = DBusInterface(rawValue: "org.pureswift.Cacao.WindowServer1")!
    public static let windowServerPath = DBusObjectPath(rawValue: "/org/pureswift/Cacao/WindowServer")!

    // MARK: Authentication

    /// polkit on the system bus, which asks the session's agent for a
    /// password when an app wants to do something that needs one. The menu
    /// bar is that agent. See `AuthenticationAgent`.
    public static let polkitName = DBusBusName(rawValue: "org.freedesktop.PolicyKit1")!
    public static let polkitAuthorityInterface = DBusInterface(rawValue: "org.freedesktop.PolicyKit1.Authority")!
    public static let polkitAuthorityPath = DBusObjectPath(rawValue: "/org/freedesktop/PolicyKit1/Authority")!
    public static let polkitAgentInterface = DBusInterface(rawValue: "org.freedesktop.PolicyKit1.AuthenticationAgent")!

    /// Where the menu bar serves the agent.
    public static let polkitAgentPath = DBusObjectPath(rawValue: "/org/pureswift/Cacao/AuthenticationAgent")!

    /// logind on the system bus, which knows the session a process is in.
    public static let loginName = DBusBusName(rawValue: "org.freedesktop.login1")!
    public static let loginManagerInterface = DBusInterface(rawValue: "org.freedesktop.login1.Manager")!
    public static let loginManagerPath = DBusObjectPath(rawValue: "/org/freedesktop/login1")!
    public static let loginSessionInterface = DBusInterface(rawValue: "org.freedesktop.login1.Session")!

    // MARK: System services

    /// The battery, from UPower on the system bus. The display device is
    /// the one UPower makes of every battery, for a desktop to show.
    public static let upowerName = DBusBusName(rawValue: "org.freedesktop.UPower")!
    public static let upowerInterface = DBusInterface(rawValue: "org.freedesktop.UPower")!
    public static let upowerPath = DBusObjectPath(rawValue: "/org/freedesktop/UPower")!
    public static let upowerDeviceInterface = DBusInterface(rawValue: "org.freedesktop.UPower.Device")!
    public static let upowerDisplayDevicePath = DBusObjectPath(rawValue: "/org/freedesktop/UPower/devices/DisplayDevice")!

    /// The computer's clock and time zone.
    public static let timedateName = DBusBusName(rawValue: "org.freedesktop.timedate1")!
    public static let timedatePath = DBusObjectPath(rawValue: "/org/freedesktop/timedate1")!
    public static let timedateInterface = DBusInterface(rawValue: "org.freedesktop.timedate1")!

    /// Bluetooth, from BlueZ on the system bus: its adapters and devices
    /// are objects under the root, listed by its object manager.
    public static let bluezName = DBusBusName(rawValue: "org.bluez")!
    public static let bluezRootPath = DBusObjectPath(rawValue: "/")!
    public static let objectManagerInterface = DBusInterface(rawValue: "org.freedesktop.DBus.ObjectManager")!
    public static let bluezAdapterInterface = DBusInterface(rawValue: "org.bluez.Adapter1")!
    public static let bluezDeviceInterface = DBusInterface(rawValue: "org.bluez.Device1")!

    /// The power mode, from power-profiles-daemon on the system bus, under
    /// the name every version of it has.
    public static let powerProfilesName = DBusBusName(rawValue: "net.hadess.PowerProfiles")!
    public static let powerProfilesInterface = DBusInterface(rawValue: "net.hadess.PowerProfiles")!
    public static let powerProfilesPath = DBusObjectPath(rawValue: "/net/hadess/PowerProfiles")!

    /// The network, from NetworkManager on the system bus: the manager,
    /// the connection the computer reaches the network through, and the
    /// Wi-Fi access point when that connection is wireless.
    public static let networkManagerName = DBusBusName(rawValue: "org.freedesktop.NetworkManager")!
    public static let networkManagerInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager")!
    public static let networkManagerPath = DBusObjectPath(rawValue: "/org/freedesktop/NetworkManager")!
    public static let networkActiveConnectionInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.Connection.Active")!
    public static let networkAccessPointInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.AccessPoint")!

    /// And for choosing a Wi-Fi network: a device, its Wi-Fi side, and the
    /// connections NetworkManager has saved.
    public static let networkDeviceInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.Device")!
    public static let networkWirelessInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.Device.Wireless")!
    public static let networkSettingsInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.Settings")!
    public static let networkSettingsPath = DBusObjectPath(rawValue: "/org/freedesktop/NetworkManager/Settings")!
    public static let networkSavedConnectionInterface = DBusInterface(rawValue: "org.freedesktop.NetworkManager.Settings.Connection")!
}
