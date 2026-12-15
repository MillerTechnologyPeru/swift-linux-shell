//
//  CacaoLoginApp.swift
//  CacaoLogin
//
//  The login screen: greetd's greeter. It covers every screen, asks who's
//  logging in and for their password, and has greetd start their session;
//  then it exits.
//
//  greetd runs it through `cacao-greeter`, which gives it a window server
//  of its own that ends with it.
//

import CacaoSDL
import CacaoShellKit
import Foundation

@main
struct CacaoLoginApp: App {

    init() {
        // The Wayland app_id.
        SDLHost.appIdentifier = "org.pureswift.Cacao.Login"
        // Its windows are the shell's, not an app's: no menus of its own.
        SDLHost.exportsMenus = false
    }

    var body: some Scene {
        WindowGroup("Login") {
            LoginView()
        }
        // The size is each screen's, from the compositor.
        .defaultSize(width: 1280, height: 720)
        .windowLayer(
            .overlay,
            edges: .all,
            exclusiveZone: -1,
            keyboardInteractivity: .exclusive,
            namespace: "cacao-login",
            screens: .all
        )
    }
}

struct LoginView: View {

    @ObservedObject var login = Login.shared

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
                Spacer()
                who
                if !login.userName.isEmpty {
                    field
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .focused($isFocused)
                        .onSubmit {
                            login.submit()
                        }
                }
                Text(login.note.isEmpty ? " " : login.note)
                    .font(.system(size: 12))
                    .frame(height: 16)
                    .foregroundStyle(.white)
                Spacer()
                HStack(spacing: 16) {
                    if login.sessions.count > 1, let session = login.session {
                        Menu(session.name) {
                            ForEach(login.sessions) { session in
                                Button((session == login.session ? "✓ " : "    ") + session.name) {
                                    login.session = session
                                }
                            }
                        }
                        .fixedSize()
                    }
                    Spacer()
                    Button("Restart") {
                        login.power("Reboot")
                    }
                    Button("Shut Down") {
                        login.power("PowerOff")
                    }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            login.start()
            isFocused = true
        }
        .onChange(of: login.session) { _, _ in
            // The menu had the keyboard; the field has it back.
            isFocused = true
        }
        .onChange(of: login.canAnswer) { _, canAnswer in
            // The field takes the keyboard back for the next question.
            if canAnswer {
                isFocused = true
            }
        }
    }

    /// Who's logging in: their name, a choice of names where there's more
    /// than one, or a field for the name where nobody's known.
    @ViewBuilder private var who: some View {
        if login.users.isEmpty {
            TextField("Name", text: $login.typedName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit {
                    login.submitName()
                }
        } else if login.users.count == 1 {
            Text(login.fullName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        } else {
            Menu(login.fullName) {
                ForEach(login.users) { user in
                    Button((user.name == login.userName ? "✓ " : "    ") + user.fullName) {
                        login.select(user)
                    }
                }
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var field: some View {
        if login.isSecret {
            SecureField(login.prompt, text: $login.response)
        } else {
            TextField(login.prompt, text: $login.response)
        }
    }

    // Nobody's settings are there yet, so it's the system's locale's way.
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = SessionLocale.locale(region: "")
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = SessionLocale.locale(region: "")
        formatter.setLocalizedDateFormatFromTemplate("EEEE MMMM d")
        return formatter
    }()
}
