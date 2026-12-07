//
//  Login.swift
//  CacaoLogin
//
//  Logging someone in through greetd: who, what PAM asks of them, and the
//  session to start.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation

/// What every screen's view shows, and the conversation with greetd.
@MainActor
final class Login: ObservableObject {

    static let shared = Login()

    /// The people who can log in. With none found, the name is typed.
    let users = LoginUser.installed

    let sessions = LoginSession.installed()

    /// The login name of who's logging in.
    @Published private(set) var userName = ""

    /// A name being typed, where there's nobody to choose.
    @Published var typedName = ""

    @Published var session: LoginSession?

    /// What the user has typed for PAM.
    @Published var response = ""

    /// What PAM asks for, as the field's placeholder.
    @Published private(set) var prompt = "Password"

    /// Whether what's typed is hidden.
    @Published private(set) var isSecret = true

    /// Whether PAM waits for an answer.
    @Published private(set) var canAnswer = false

    /// What to tell the user below the field.
    @Published private(set) var note = ""

    private var client: GreetdClient?

    /// Whether greetd is in the middle of logging someone in.
    private var isLoggingIn = false

    /// Whether this try has been given an answer.
    private var didAnswer = false

    /// Requests are made one at a time; a newer one drops what an older
    /// one would have done next.
    private var generation = 0

    private init() {
        let last = Self.lastChoices
        session = LoginSession.preferred(among: sessions, last: last["session"])
        userName = users.first { $0.name == last["user"] }?.name ?? users.first?.name ?? ""
    }

    /// The full name of who's logging in.
    var fullName: String {
        users.first { $0.name == userName }?.fullName ?? userName
    }

    /// Connects to greetd and asks about the first user.
    func start() {
        guard client == nil else { return }
        guard let path = GreetdClient.socketPath else {
            print("[CacaoLogin] Not run by greetd: GREETD_SOCK isn't set")
            exit(1)
        }
        do {
            client = try GreetdClient(path: path)
        } catch {
            print("[CacaoLogin] greetd doesn't answer: \(error)")
            exit(1)
        }
        if !userName.isEmpty {
            begin()
        }
    }

    // MARK: From the view

    /// Logs someone else in.
    func select(_ user: LoginUser) {
        guard user.name != userName || !isLoggingIn else { return }
        userName = user.name
        note = ""
        begin()
    }

    /// The typed name, where there's nobody to choose.
    func submitName() {
        let name = typedName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        userName = name
        note = ""
        begin()
    }

    /// Gives PAM what's typed, or starts over after a try that ended.
    func submit() {
        guard canAnswer else {
            if !isLoggingIn, !userName.isEmpty {
                begin()
            }
            return
        }
        let answer = response
        response = ""
        canAnswer = false
        didAnswer = true
        note = "Checking…"
        ask(.postAuthMessageResponse(answer))
    }

    // MARK: With greetd

    /// Starts logging the user in, giving up on whoever was before.
    private func begin() {
        generation += 1
        let generation = generation
        let wasLoggingIn = isLoggingIn
        let name = userName
        canAnswer = false
        didAnswer = false
        response = ""
        isLoggingIn = true
        Task {
            guard let client else { return }
            if wasLoggingIn {
                _ = try? await client.send(.cancelSession)
            }
            guard generation == self.generation else { return }
            await handle(try? await client.send(.createSession(username: name)), generation: generation)
        }
    }

    private func ask(_ request: GreetdRequest) {
        let generation = generation
        Task {
            guard let client else { return }
            await handle(try? await client.send(request), generation: generation)
        }
    }

    private func handle(_ response: GreetdResponse?, generation: Int) async {
        guard generation == self.generation, let client else { return }
        switch response {
        case let .authMessage(kind, text):
            switch kind {
            case .secret, .visible:
                let label = AuthenticationHelper.label(prompt: text)
                prompt = label.isEmpty ? "Password" : label
                isSecret = kind == .secret
                canAnswer = true
                if note == "Checking…" {
                    note = ""
                }
            case .info, .error:
                // Read, and then PAM goes on.
                note = text
                await handle(try? await client.send(.postAuthMessageResponse(nil)), generation: generation)
            }
        case .success:
            await startSession(generation: generation)
        case let .error(isAuthentication, description):
            print("[CacaoLogin] Not logged in: \(description)")
            _ = try? await client.send(.cancelSession)
            guard generation == self.generation else { return }
            isLoggingIn = false
            // A try that fails before it's answered would fail again: it
            // waits for Return.
            if didAnswer {
                begin()
                note = isAuthentication ? "That wasn't the password. Try again." : "Logging in didn't work. Try again."
            } else {
                note = "Logging in isn't possible right now."
            }
        case nil:
            print("[CacaoLogin] greetd stopped answering")
            exit(1)
        }
    }

    /// The user is who they say: greetd starts their session when this
    /// greeter has gone.
    private func startSession(generation: Int) async {
        guard let client, let session else {
            note = "There's no session to log in to."
            return
        }
        note = "Logging in…"
        let environment = ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_DESKTOP=\(session.id)"]
        switch try? await client.send(.startSession(command: session.command, environment: environment)) {
        case .success:
            Self.lastChoices = ["user": userName, "session": session.id]
            exit(0)
        case let .error(_, description):
            print("[CacaoLogin] The session didn't start: \(description)")
            _ = try? await client.send(.cancelSession)
            isLoggingIn = false
            note = "The session didn't start."
        default:
            print("[CacaoLogin] greetd stopped answering")
            exit(1)
        }
    }

    // MARK: Power

    /// Restarts the computer or turns it off, through logind.
    func power(_ method: String) {
        Task {
            do {
                let connection = try await DBusConnection.connect(to: .system)
                try await connection.callMethod(
                    destination: ShellDBus.loginName,
                    path: ShellDBus.loginManagerPath,
                    interface: ShellDBus.loginManagerInterface,
                    method: DBusMember(rawValue: method)!,
                    arguments: [.boolean(false)]
                )
            } catch {
                print("[CacaoLogin] \(method) didn't work: \(error)")
                note = "That didn't work."
            }
        }
    }

    // MARK: Last time

    /// Who logged in last and to what, kept where the greeter's user may
    /// write; where it may not, the first of each is offered every time.
    private static var choicesURL: URL {
        let environment = ProcessInfo.processInfo.environment
        let state = environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/state"
        return URL(fileURLWithPath: state).appendingPathComponent("cacao-login.json")
    }

    private static var lastChoices: [String: String] {
        get {
            guard let data = try? Data(contentsOf: choicesURL) else { return [:] }
            return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        }
        set {
            let url = choicesURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(newValue).write(to: url, options: .atomic)
        }
    }
}
