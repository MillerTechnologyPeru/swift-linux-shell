//
//  NotificationBanners.swift
//  CacaoMenuBar
//
//  Apps' notifications, shown as banners at the top right of the screen,
//  below the menu bar. The menu bar runs the desktop's notification server.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// The notifications: one banner at a time, the rest waiting in the order
/// they came, and the list of those not dealt with, which the bell in the
/// menu bar opens.
@MainActor
final class Notifications: ObservableObject {

    static let shared = Notifications()

    static let bannerWindowID = "notification-banner"

    /// How long a banner shows when its app leaves it to the server.
    static let defaultDuration: Duration = .seconds(5)

    /// The banner showing.
    @Published private(set) var current: DesktopNotification?

    /// Those not dealt with, the newest first.
    @Published private(set) var list: [DesktopNotification] = []

    /// What the settings have apps do.
    @Published private(set) var rules = NotificationRules()

    private var options = DesktopOptions()

    /// Opens and closes the banner's window, from views that have them.
    var openWindow: OpenWindowAction?
    var dismissWindow: DismissWindowAction?

    private var waiting: [DesktopNotification] = []

    private var server: NotificationServer?

    private var expiry: Task<Void, Never>?

    /// Whether the pointer is on the banner, which keeps it from expiring.
    private var isHovered = false

    private init() { }

    /// Serves `org.freedesktop.Notifications`, unless another process does.
    func start() async {
        guard server == nil else { return }
        do {
            let connection = try await DBusConnection.connect(to: .session)
            let server = NotificationServer(connection: connection) { hint, name in
                await Self.entryID(hint: hint, name: name)
            }
            guard try await server.start() else {
                print("[CacaoMenuBar] Another process shows notifications")
                await connection.close()
                return
            }
            self.server = server
            Task { [weak self] in
                for await options in DesktopOptions.follow(NotificationRules.namespaces) {
                    guard let self else { return }
                    self.options = options
                    self.rules = NotificationRules(options)
                    await server.follow(self.rules)
                }
            }
            Task { [weak self] in
                for await event in server.events {
                    self?.handle(event)
                }
            }
        } catch {
            print("[CacaoMenuBar] Notifications aren't available: \(error)")
        }
    }

    /// The desktop entry of an app that notified: the one it names, or the
    /// one with its name.
    private static func entryID(hint: String?, name: String) -> String? {
        let catalog = AppCatalog.shared
        if let hint, let entry = catalog.entry(forAppID: hint) {
            return entry.id
        }
        guard !name.isEmpty else { return nil }
        let entry = catalog.shown.first { $0.name == name || $0.untranslatedName == name }
            ?? catalog.entry(forAppID: name)
        return entry?.id
    }

    /// Settings lists the apps that notified.
    private func remember(_ app: String) {
        guard !app.isEmpty, !options[.notifyingApps].contains(app), let server else { return }
        options[.notifyingApps].append(app)
        let apps = options[.notifyingApps]
        Task {
            try? await DesktopOption.notifyingApps.set(apps, on: server.connection)
        }
    }

    // MARK: From the list

    func setDoNotDisturb(_ isOn: Bool) {
        guard let server else { return }
        Task {
            try? await DesktopOption.showsBanners.set(!isOn, on: server.connection)
        }
    }

    /// Clicking one in the list: its default action, or closing it.
    func choose(_ notification: DesktopNotification) {
        guard let server else { return }
        Task {
            if notification.hasDefaultAction {
                await server.invoke(notification.id, action: "default")
            } else {
                await server.close(notification.id, reason: .dismissed)
            }
        }
    }

    func close(_ notification: DesktopNotification) {
        guard let server else { return }
        Task { await server.close(notification.id, reason: .dismissed) }
    }

    func closeAll() {
        guard let server else { return }
        Task { await server.closeAll() }
    }

    // MARK: From the banner

    /// The pointer moved over the banner or off it. As on a Mac, a banner
    /// doesn't go away while the pointer is on it, so it can be clicked: its
    /// time starts over when the pointer leaves.
    func hover(_ isInside: Bool) {
        isHovered = isInside
        guard let current else { return }
        if isInside {
            expiry?.cancel()
            expiry = nil
        } else {
            scheduleExpiry(for: current)
        }
    }

    /// Clicking the banner: its default action, or closing it.
    func click() {
        guard let current else { return }
        if current.hasDefaultAction {
            invoke("default")
        } else {
            dismiss()
        }
    }

    /// One of the banner's buttons.
    func invoke(_ key: String) {
        guard let current, let server else { return }
        let id = current.id
        Task { await server.invoke(id, action: key) }
    }

    /// The banner's close button.
    func dismiss() {
        guard let current, let server else { return }
        let id = current.id
        Task { await server.close(id, reason: .dismissed) }
    }

    // MARK: From the server

    private func handle(_ event: NotificationServer.Event) {
        switch event {
        case let .posted(notification):
            remember(notification.appID)
            list.removeAll { $0.id == notification.id }
            list.insert(notification, at: 0)
            guard notification.showsBanner else {
                // One shown before, replaced by one that isn't to be.
                withdraw(notification.id)
                if !notification.isSilent, notification.urgency != .low {
                    Volume.shared.playAlert()
                }
                break
            }
            if current?.id == notification.id {
                // Replaced in place: the new text, and the time starts over.
                current = notification
                scheduleExpiry(for: notification)
            } else if let index = waiting.firstIndex(where: { $0.id == notification.id }) {
                waiting[index] = notification
            } else {
                waiting.append(notification)
            }
        case let .closed(id):
            list.removeAll { $0.id == id }
            withdraw(id)
        }
        showNext()
    }

    /// Takes a banner away, or one waiting.
    private func withdraw(_ id: UInt32) {
        if current?.id == id {
            current = nil
            expiry?.cancel()
            // The window closes under the pointer, which may not be heard
            // leaving.
            isHovered = false
        } else {
            waiting.removeAll { $0.id == id }
        }
    }

    private func showNext() {
        if current == nil, !waiting.isEmpty {
            let next = waiting.removeFirst()
            current = next
            if !next.isSilent, next.urgency != .low {
                Volume.shared.playAlert()
            }
            scheduleExpiry(for: next)
        }
        if current != nil {
            openWindow?(id: Self.bannerWindowID)
        } else {
            dismissWindow?(id: Self.bannerWindowID)
        }
    }

    private func scheduleExpiry(for notification: DesktopNotification) {
        expiry?.cancel()
        expiry = nil
        guard !isHovered else { return }
        let duration: Duration?
        switch notification.expireTimeout {
        case 0:
            duration = nil
        case ..<0:
            // Critical ones wait to be closed, as the specification asks.
            duration = notification.urgency == .critical ? nil : Self.defaultDuration
        default:
            duration = .milliseconds(Int(notification.expireTimeout))
        }
        guard let duration, let server else { return }
        let id = notification.id
        expiry = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            // It's in the list from then on, unless its app wants it gone.
            self.withdraw(id)
            self.showNext()
            await server.bannerEnded(id)
        }
    }
}

/// A notification's banner: the app's name, the summary and the body, with
/// its buttons. Clicking it does the default action.
struct NotificationBanner: View {

    @ObservedObject var notifications = Notifications.shared

    var body: some View {
        if let notification = notifications.current {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "bell")
                        .foregroundStyle(.secondary)
                    Text(notification.appName.isEmpty ? "Notification" : notification.appName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        notifications.dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
                // The buttons in a column at the right, as on a Mac, so the
                // body keeps two lines in the banner's height.
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notification.summary)
                            .font(.headline)
                            .lineLimit(1)
                        if !notification.body.isEmpty {
                            Text(notification.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    // Its own height, not a share of the banner's with the
                    // spacer below, which would cut the body to one line.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !notification.buttons.isEmpty {
                        VStack(alignment: .trailing, spacing: 6) {
                            ForEach(notification.buttons, id: \.key) { action in
                                Button(action.label) {
                                    notifications.invoke(action.key)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture {
                notifications.click()
            }
            .onHover { isInside in
                notifications.hover(isInside)
            }
        }
    }
}
