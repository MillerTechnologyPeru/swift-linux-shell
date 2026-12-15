//
//  CacaoLockScreenApp.swift
//  CacaoLockScreen
//
//  The lock screen. It locks the session when it starts, covers every
//  screen, and unlocks for the user's password; then it exits.
//
//  The compositor holds the lock, over ext-session-lock: if this goes away
//  without unlocking, the session stays locked until it's run again.
//

import CacaoSDL
import CacaoShellKit
import Foundation

@main
struct CacaoLockScreenApp: App {

    init() {
        // The Wayland app_id.
        SDLHost.appIdentifier = "org.pureswift.Cacao.LockScreen"
        // Its windows are the shell's, not an app's: no menus of its own.
        SDLHost.exportsMenus = false
    }

    var body: some Scene {
        WindowGroup("Lock Screen") {
            LockView()
        }
        // The size is each screen's, from the compositor.
        .defaultSize(width: 1280, height: 720)
        .windowLayer(
            .sessionLock,
            edges: .all,
            exclusiveZone: -1,
            keyboardInteractivity: .exclusive,
            namespace: "cacao-lock-screen",
            screens: .all
        )
    }
}

/// What every screen's view shows: the password typed so far, and how the
/// last try went.
@MainActor
final class LockSession: ObservableObject {

    static let shared = LockSession()

    @Published var password = ""

    @Published var isChecking = false

    /// Whether the last password tried was wrong.
    @Published var didFail = false

    /// What came while it's locked, or before, as the settings let it be
    /// shown.
    @Published var notifications: [LockScreenNotification] = []

    /// Follows the notifications until the program ends.
    func followNotifications() async {
        for await notifications in LockScreenNotification.follow() {
            self.notifications = LockScreenNotification.lines(notifications)
        }
    }

    /// The user's full name, or their login name.
    let userName: String = {
        // The GECOS field: the name, then a comma before the rest.
        let full = NSFullUserName().split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return full.trimmingCharacters(in: .whitespaces).isEmpty ? NSUserName() : full
    }()

    /// Checks the password, and unlocks the session if it's the user's.
    func submit() {
        guard !isChecking, !password.isEmpty else { return }
        let tried = password
        isChecking = true
        didFail = false
        Task {
            let isRight = await PasswordCheck.check(tried)
            isChecking = false
            password = ""
            if isRight {
                unlock()
            } else {
                didFail = true
            }
        }
    }

    private func unlock() {
        SDLHost.unlockSession()
        // The compositor has heard by now, and there's nothing left to
        // show.
        exit(0)
    }
}

struct LockView: View {

    @ObservedObject var session = LockSession.shared

    @FocusState private var isFocused: Bool

    var body: some View {
        ZStack {
            Color(red: 0.09, green: 0.10, blue: 0.14)
            VStack(spacing: 10) {
                Spacer()
                TimelineView(.everyMinute) { context in
                    VStack(spacing: 4) {
                        Text(Self.time.string(from: context.date))
                            .font(.system(size: 72, weight: .light))
                            .monospacedDigit()
                        Text(Self.day.string(from: context.date))
                            .font(.system(size: 18))
                    }
                    .foregroundStyle(.white)
                }
                LockScreenNotifications(notifications: session.notifications)
                Spacer()
                Text(session.userName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                SecureField("Password", text: $session.password)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .focused($isFocused)
                    .disabled(session.isChecking)
                    .onSubmit {
                        session.submit()
                    }
                Text(message)
                    .font(.system(size: 12))
                    .frame(height: 16)
                    .foregroundStyle(.white)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Without a compositor that locks, there's nothing to do: a
            // window over the session would only look like a lock.
            guard SDLHost.canLockSession else {
                print("[CacaoLockScreen] The compositor doesn't lock sessions")
                exit(1)
            }
            isFocused = true
        }
        .task {
            await session.followNotifications()
        }
        .onChange(of: session.isChecking) { _, isChecking in
            // The field takes the keyboard back for the next try.
            if !isChecking {
                isFocused = true
            }
        }
    }

    private var message: String {
        if session.isChecking {
            return "Checking…"
        }
        return session.didFail ? "That wasn't the password. Try again." : "Enter your password to unlock"
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("h:mm")
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEE MMMM d")
        return formatter
    }()
}

/// The first few notifications, each in a box below the time.
private struct LockScreenNotifications: View {

    let notifications: [LockScreenNotification]

    private static let limit = 4

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(notifications.prefix(Self.limit))) { notification in
                VStack(alignment: .leading, spacing: 2) {
                    Text(notification.appName)
                        .font(.system(size: 11))
                        .opacity(0.7)
                        .lineLimit(1)
                    Text(notification.summary)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if !notification.body.isEmpty {
                        Text(notification.body)
                            .font(.system(size: 12))
                            .lineLimit(2)
                    }
                }
                .frame(width: 336, alignment: .leading)
                .padding(12)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            if notifications.count > Self.limit {
                Text("\(notifications.count - Self.limit) more")
                    .font(.system(size: 12))
            }
        }
        .foregroundStyle(.white)
        .padding(.top, notifications.isEmpty ? 0 : 28)
    }
}
