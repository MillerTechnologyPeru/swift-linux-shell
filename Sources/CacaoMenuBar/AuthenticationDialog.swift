//
//  AuthenticationDialog.swift
//  CacaoMenuBar
//
//  Asking for a password when an app wants to do something only an
//  administrator may. The menu bar is the session's polkit agent.
//

import CacaoSDL
import CacaoShellKit
import DBus
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The requests to ask about: one dialog at a time, the rest waiting in
/// the order they came.
@MainActor
final class Authentication: ObservableObject {

    static let shared = Authentication()

    static let windowID = "authentication"

    /// The request the dialog asks about.
    @Published private(set) var current: AuthenticationRequest?

    /// What the user has typed.
    @Published var response = ""

    /// What PAM asks for, as the field's placeholder.
    @Published private(set) var prompt = "Password"

    /// Whether what's typed is hidden.
    @Published private(set) var isSecret = true

    /// Whether the helper waits for an answer. It doesn't while it starts
    /// or checks one.
    @Published private(set) var canAnswer = false

    /// What to tell the user below the field.
    @Published private(set) var note = ""

    /// Who the password is asked of: their name, and their login name.
    @Published private(set) var userName = ""

    /// Opens and closes the dialog's window, from views that have them.
    var openWindow: OpenWindowAction?
    var dismissWindow: DismissWindowAction?

    private var waiting: [AuthenticationRequest] = []

    private var agent: AuthenticationAgent?

    private var isStarted = false

    private var helper: AuthenticationHelper?

    private var listening: Task<Void, Never>?

    private var loginName = ""

    /// Whether the helper running has been given an answer.
    private var didAnswer = false

    private init() { }

    /// Registers as the session's polkit agent, unless there's no polkit
    /// or the session already has one.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        guard AuthenticationHelper.path != nil else {
            print("[CacaoMenuBar] No polkit helper: not asking for passwords")
            return
        }
        do {
            let connection = try await DBusConnection.connect(to: .system)
            guard let session = await AuthenticationAgent.sessionID(on: connection) else {
                print("[CacaoMenuBar] Not in a login session: not asking for passwords")
                await connection.close()
                return
            }
            let agent = AuthenticationAgent(connection: connection)
            try await agent.start(sessionID: session)
            self.agent = agent
            Task { [weak self] in
                for await event in agent.events {
                    self?.handle(event)
                }
            }
        } catch {
            print("[CacaoMenuBar] Not the session's polkit agent: \(error)")
        }
    }

    // MARK: From the dialog

    /// Gives the helper what's typed.
    func submit() {
        guard canAnswer, let helper else { return }
        helper.answer(response)
        response = ""
        canAnswer = false
        didAnswer = true
        note = "Checking…"
    }

    func cancel() {
        finish(.cancelled)
    }

    // MARK: From the agent

    private func handle(_ event: AuthenticationAgent.Event) {
        switch event {
        case let .began(request):
            waiting.append(request)
        case let .ended(cookie):
            if current?.cookie == cookie {
                stopHelper()
                current = nil
            } else {
                waiting.removeAll { $0.cookie == cookie }
            }
        }
        showNext()
    }

    private func showNext() {
        if current == nil, !waiting.isEmpty {
            let next = waiting.removeFirst()
            current = next
            response = ""
            note = ""
            ask(next)
        }
        if current != nil {
            openWindow?(id: Self.windowID)
        } else {
            dismissWindow?(id: Self.windowID)
        }
    }

    /// Finds who to ask, and starts the first try.
    private func ask(_ request: AuthenticationRequest) {
        guard let user = request.user(preferring: getuid()), let entry = getpwuid(user) else {
            print("[CacaoMenuBar] Nobody to ask for \(request.actionID)")
            finish(.failed)
            return
        }
        loginName = String(cString: entry.pointee.pw_name)
        // The GECOS field: the name, then a comma before the rest.
        let full = entry.pointee.pw_gecos.map { String(cString: $0) } ?? ""
        let name = full.split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        userName = name.trimmingCharacters(in: .whitespaces).isEmpty ? loginName : name
        startHelper()
    }

    /// One try: a helper that asks, and says whether the answer was right.
    private func startHelper() {
        stopHelper()
        guard let current, let path = AuthenticationHelper.path else {
            finish(.failed)
            return
        }
        let helper: AuthenticationHelper
        do {
            helper = try AuthenticationHelper(user: loginName, cookie: current.cookie, path: path)
        } catch {
            print("[CacaoMenuBar] The polkit helper didn't start: \(error)")
            finish(.failed)
            return
        }
        self.helper = helper
        didAnswer = false
        canAnswer = false
        listening = Task { [weak self] in
            for await event in helper.events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
    }

    private func stopHelper() {
        listening?.cancel()
        listening = nil
        helper?.stop()
        helper = nil
        canAnswer = false
    }

    private func handle(_ event: AuthenticationHelper.Event) {
        switch event {
        case let .prompt(text, isSecret):
            let label = AuthenticationHelper.label(prompt: text)
            prompt = label.isEmpty ? "Password" : label
            self.isSecret = isSecret
            canAnswer = true
            if note == "Checking…" {
                note = ""
            }
        case let .info(text), let .error(text):
            note = text
        case .success:
            finish(.authenticated)
        case .failure:
            // A helper that fails before it's answered would fail again.
            guard didAnswer else {
                finish(.failed)
                return
            }
            startHelper()
            note = "That wasn't the password. Try again."
        }
    }

    /// Ends the request the dialog asks about. The agent says so back,
    /// which closes the dialog or shows the next.
    private func finish(_ outcome: AuthenticationAgent.Outcome) {
        guard let current, let agent else { return }
        stopHelper()
        let cookie = current.cookie
        Task { await agent.finish(cookie, outcome) }
    }
}

/// The dialog: what's asked, whose password, and a field for it.
struct AuthenticationDialog: View {

    @ObservedObject var authentication = Authentication.shared

    @FocusState private var isFocused: Bool

    var body: some View {
        if let request = authentication.current {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lock")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(request.message.isEmpty ? "Authentication is needed" : request.message)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Enter the password for \(authentication.userName) to allow this.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                field
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .disabled(!authentication.canAnswer)
                    .onSubmit {
                        authentication.submit()
                    }
                Text(authentication.note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        authentication.cancel()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Authenticate") {
                        authentication.submit()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!authentication.canAnswer)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                isFocused = true
            }
            .onChange(of: authentication.canAnswer) { _, canAnswer in
                // The field takes the keyboard back for the next try.
                if canAnswer {
                    isFocused = true
                }
            }
        }
    }

    @ViewBuilder private var field: some View {
        if authentication.isSecret {
            SecureField(authentication.prompt, text: $authentication.response)
        } else {
            TextField(authentication.prompt, text: $authentication.response)
        }
    }
}
