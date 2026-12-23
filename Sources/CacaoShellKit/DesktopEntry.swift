//
//  DesktopEntry.swift
//  CacaoShellKit
//

import Foundation

/// An application's freedesktop desktop entry: what the dock shows for a
/// launcher, and how running windows are matched to it.
///
/// The `[Desktop Entry]` group is read, with its localized keys in the
/// language of the session, and the `[Desktop Action …]` groups it lists.
public struct DesktopEntry: Equatable, Hashable, Sendable {

    /// Something else the app does, from a `[Desktop Action …]` group: what
    /// an icon's menu offers beside opening it, such as Steam's Library.
    public struct Action: Equatable, Hashable, Sendable {

        /// The action's ID, the group's name after `Desktop Action`.
        public let id: String

        public var name: String

        public var icon: String?

        /// The command line, with field codes still in it.
        public var exec: String?

        public init(id: String, name: String, icon: String? = nil, exec: String? = nil) {
            self.id = id
            self.name = name
            self.icon = icon
            self.exec = exec
        }

        /// The command to run, split into arguments with field codes removed.
        public var commandLine: [String]? {
            DesktopEntry.commandLine(exec)
        }
    }


    /// The desktop file ID: the file's path below `applications/` with `/`
    /// replaced by `-` and without `.desktop`. Wayland `app_id`s usually
    /// match it.
    public let id: String

    /// The name, in the session's language when the entry has it there.
    public var name: String

    /// The name as written in `Name`, without a language: searched beside
    /// the translation.
    public var untranslatedName: String

    public var genericName: String?

    public var comment: String?

    /// An icon name to look up in the icon theme, or an absolute path.
    public var icon: String?

    /// The command line, with field codes such as `%f` still in it.
    public var exec: String?

    /// The `app_id` or X11 class the app's windows have, when it differs
    /// from the desktop file ID.
    public var startupWMClass: String?

    public var categories: [String]

    /// Whether the entry is hidden from launchers.
    public var noDisplay: Bool

    /// Whether the entry is deleted, as when a user overrides a system one.
    public var hidden: Bool

    /// Whether it runs in a terminal.
    public var terminal: Bool

    /// Words it's found by, in the session's language when it has them.
    public var keywords: [String]

    /// The desktops it's only shown in, when not empty.
    public var onlyShowIn: [String]

    /// The desktops it isn't shown in.
    public var notShowIn: [String]

    /// A program that has to be installed for the entry to be shown: a
    /// path, or a name looked for in `PATH`.
    public var tryExec: String?

    /// The other things it does, in the order the entry lists them.
    public var actions: [Action]

    public init(
        id: String,
        name: String,
        genericName: String? = nil,
        comment: String? = nil,
        icon: String? = nil,
        exec: String? = nil,
        startupWMClass: String? = nil,
        categories: [String] = [],
        noDisplay: Bool = false,
        hidden: Bool = false,
        terminal: Bool = false,
        untranslatedName: String? = nil,
        keywords: [String] = [],
        onlyShowIn: [String] = [],
        notShowIn: [String] = [],
        tryExec: String? = nil,
        actions: [Action] = []
    ) {
        self.id = id
        self.name = name
        self.untranslatedName = untranslatedName ?? name
        self.genericName = genericName
        self.comment = comment
        self.icon = icon
        self.exec = exec
        self.startupWMClass = startupWMClass
        self.categories = categories
        self.noDisplay = noDisplay
        self.hidden = hidden
        self.terminal = terminal
        self.keywords = keywords
        self.onlyShowIn = onlyShowIn
        self.notShowIn = notShowIn
        self.tryExec = tryExec
        self.actions = actions
    }
}

// MARK: - Parsing

public extension DesktopEntry {

    /// Parses the contents of a desktop file. Returns nil if it is not an
    /// application or has no name.
    ///
    /// - Parameter languages: The languages to read localized keys in, most
    ///   wanted first, as `Locale.desktopLanguages` gives them; by default
    ///   the session's.
    init?(id: String, contents: String, languages: [String] = DesktopEntry.sessionLanguages) {
        // Each group's keys, localized ones with their language: Name[es].
        var groups = [String: [String: String]]()
        var group: String?
        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("[") {
                group = line.hasSuffix("]") ? String(line.dropFirst().dropLast()) : nil
                continue
            }
            guard let group, let separator = line.firstIndex(of: "=") else {
                continue
            }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            // The first of a key wins, as the specification has it.
            if groups[group, default: [:]][key] == nil {
                groups[group, default: [:]][key] = value
            }
        }
        guard let values = groups["Desktop Entry"], values["Type"] == "Application",
              let untranslatedName = values["Name"].map(Self.unescape)
        else {
            return nil
        }
        func localized(_ key: String, in values: [String: String]) -> String? {
            for language in languages {
                if let value = values["\(key)[\(language)]"] { return Self.unescape(value) }
            }
            return values[key].map(Self.unescape)
        }
        func list(_ key: String, localized isLocalized: Bool = false) -> [String] {
            let raw = isLocalized
                ? languages.lazy.compactMap { values["\(key)[\($0)]"] }.first ?? values[key]
                : values[key]
            return raw.map(Self.splitList) ?? []
        }
        let actions = list("Actions").compactMap { actionID -> Action? in
            guard let action = groups["Desktop Action \(actionID)"], let name = localized("Name", in: action) else {
                return nil
            }
            return Action(id: actionID, name: name, icon: action["Icon"].map(Self.unescape), exec: action["Exec"].map(Self.unescape))
        }
        self.init(
            id: id,
            name: localized("Name", in: values) ?? untranslatedName,
            genericName: localized("GenericName", in: values),
            comment: localized("Comment", in: values),
            icon: values["Icon"].map(Self.unescape),
            exec: values["Exec"].map(Self.unescape),
            startupWMClass: values["StartupWMClass"].map(Self.unescape),
            categories: list("Categories"),
            noDisplay: values["NoDisplay"] == "true",
            hidden: values["Hidden"] == "true",
            terminal: values["Terminal"] == "true",
            untranslatedName: untranslatedName,
            keywords: list("Keywords", localized: true),
            onlyShowIn: list("OnlyShowIn"),
            notShowIn: list("NotShowIn"),
            tryExec: values["TryExec"].map(Self.unescape),
            actions: actions
        )
    }

    /// The languages of the session, most wanted first, for localized keys:
    /// from `LC_ALL`, `LC_MESSAGES` or `LANG`, as the specification matches
    /// them. `es_PE.UTF-8@euro` gives `es_PE@euro`, `es_PE`, `es@euro`, `es`.
    static var sessionLanguages: [String] {
        languages(environment: ProcessInfo.processInfo.environment)
    }

    static func languages(environment: [String: String]) -> [String] {
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy
            .compactMap { environment[$0] }
            .first { !$0.isEmpty } ?? ""
        guard locale != "C", locale != "POSIX", !locale.hasPrefix("C.") else { return [] }
        var rest = Substring(locale)
        var modifier: Substring?
        if let at = rest.firstIndex(of: "@") {
            modifier = rest[rest.index(after: at)...]
            rest = rest[..<at]
        }
        if let dot = rest.firstIndex(of: ".") {
            rest = rest[..<dot]
        }
        let parts = rest.split(separator: "_", maxSplits: 1)
        guard let language = parts.first.map(String.init), !language.isEmpty else { return [] }
        let country = parts.count > 1 ? String(parts[1]) : nil
        var languages = [String]()
        if let country, let modifier { languages.append("\(language)_\(country)@\(modifier)") }
        if let country { languages.append("\(language)_\(country)") }
        if let modifier { languages.append("\(language)@\(modifier)") }
        languages.append(language)
        return languages
    }

    /// A list value, `a;b;c;`, split on the semicolons that aren't escaped.
    private static func splitList(_ value: String) -> [String] {
        var items = [String]()
        var current = ""
        var escaped = false
        for character in value {
            if escaped {
                current.append(character == ";" ? ";" : "\\")
                if character != ";" { current.append(character) }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == ";" {
                items.append(unescape(current))
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { items.append(unescape(current)) }
        return items.filter { !$0.isEmpty }
    }

    /// Whether a window with this Wayland `app_id` belongs to the entry.
    func matches(appID: String) -> Bool {
        appID == id
            || appID == startupWMClass
            || appID.lowercased() == id.lowercased()
            // The last part alone, as GTK apps give the program's name:
            // nautilus is org.gnome.Nautilus.
            || (!appID.isEmpty && id.lowercased().hasSuffix("." + appID.lowercased()))
    }

    /// The command to run, split into arguments with field codes removed.
    /// Files and URLs are not passed yet.
    var commandLine: [String]? {
        Self.commandLine(exec)
    }

    static func commandLine(_ exec: String?) -> [String]? {
        guard let exec else {
            return nil
        }
        let arguments = Self.splitArguments(exec).filter { argument in
            // %f %F %u %U %i %c %k and deprecated codes stand alone.
            !(argument.count == 2 && argument.hasPrefix("%"))
        }
        return arguments.isEmpty ? nil : arguments.map { $0.replacingOccurrences(of: "%%", with: "%") }
    }

    private static func unescape(_ value: String) -> String {
        var result = ""
        var iterator = value.makeIterator()
        while let character = iterator.next() {
            guard character == "\\", let next = iterator.next() else {
                result.append(character)
                continue
            }
            switch next {
            case "s": result.append(" ")
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "\\": result.append("\\")
            default:
                result.append(character)
                result.append(next)
            }
        }
        return result
    }

    /// Splits an Exec value on spaces, honoring double quotes.
    private static func splitArguments(_ exec: String) -> [String] {
        var arguments = [String]()
        var current = ""
        var quoted = false
        var escaped = false
        var hasArgument = false
        for character in exec {
            if escaped {
                current.append(character)
                escaped = false
            } else if quoted && character == "\\" {
                escaped = true
            } else if character == "\"" {
                quoted.toggle()
                hasArgument = true
            } else if character == " " && !quoted {
                if hasArgument || !current.isEmpty {
                    arguments.append(current)
                }
                current = ""
                hasArgument = false
            } else {
                current.append(character)
            }
        }
        if hasArgument || !current.isEmpty {
            arguments.append(current)
        }
        return arguments
    }
}

// MARK: - Search

public extension DesktopEntry {

    /// The `applications` folders to search, most important first:
    /// `$XDG_DATA_HOME` then each of `$XDG_DATA_DIRS`.
    static func applicationDirectories(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let dataHome = environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.local/share"
        let dataDirectories = environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return ([dataHome] + dataDirectories.split(separator: ":").map(String.init))
            .map { URL(fileURLWithPath: $0).appendingPathComponent("applications", isDirectory: true) }
    }

    /// The application entry with an ID, from the first folder that has it:
    /// for an app whose entry was written after the others were read, as
    /// Perry writes a Mac app's when it first runs.
    static func named(_ id: String, in directories: [URL] = applicationDirectories()) -> DesktopEntry? {
        guard !id.isEmpty, !id.contains("/") else { return nil }
        for directory in directories {
            let url = directory.appendingPathComponent(id + ".desktop")
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            guard let entry = DesktopEntry(id: id, contents: contents), !entry.hidden else { return nil }
            return entry
        }
        return nil
    }

    /// Every application entry in the given folders. Where two have the same
    /// ID, the one in the earlier folder wins, and hidden ones are dropped.
    static func installed(in directories: [URL] = applicationDirectories()) -> [DesktopEntry] {
        var entries = [String: DesktopEntry]()
        let fileManager = FileManager.default
        for directory in directories {
            // Paths relative to the folder, which make the ID.
            guard let enumerator = fileManager.enumerator(atPath: directory.path) else {
                continue
            }
            for case let relative as String in enumerator where relative.hasSuffix(".desktop") {
                let url = directory.appendingPathComponent(relative)
                let id = String(relative.dropLast(".desktop".count)).replacingOccurrences(of: "/", with: "-")
                guard entries[id] == nil,
                      let contents = try? String(contentsOf: url, encoding: .utf8),
                      let entry = DesktopEntry(id: id, contents: contents)
                else {
                    continue
                }
                entries[id] = entry
            }
        }
        return entries.values
            .filter { !$0.hidden }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Showing and finding

public extension DesktopEntry {

    /// The desktops of the session, from `XDG_CURRENT_DESKTOP`: Cacao's
    /// session sets `Cacao`, which is assumed without it.
    static func currentDesktops(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        let desktops = (environment["XDG_CURRENT_DESKTOP"] ?? "").split(separator: ":").map(String.init)
        return desktops.isEmpty ? ["Cacao"] : desktops
    }

    /// Whether a program is installed: an absolute path that can be run,
    /// or a name found in `PATH`.
    static func isInstalled(_ program: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let fileManager = FileManager.default
        if program.hasPrefix("/") {
            return fileManager.isExecutableFile(atPath: program)
        }
        let path = environment["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/bin:/usr/bin:/bin"
        return path.split(separator: ":").contains { fileManager.isExecutableFile(atPath: "\($0)/\(program)") }
    }

    /// Whether launchers list it on these desktops: not `NoDisplay` or
    /// `Hidden`, in `OnlyShowIn` when that names any, not in `NotShowIn`,
    /// and with its `TryExec` program installed.
    func isShown(
        desktops: [String] = DesktopEntry.currentDesktops(),
        isInstalled: (String) -> Bool = { DesktopEntry.isInstalled($0) }
    ) -> Bool {
        if noDisplay || hidden { return false }
        let desktops = Set(desktops.map { $0.lowercased() })
        if !onlyShowIn.isEmpty, desktops.isDisjoint(with: onlyShowIn.map { $0.lowercased() }) { return false }
        if !desktops.isDisjoint(with: notShowIn.map { $0.lowercased() }) { return false }
        if let tryExec, !tryExec.isEmpty, !isInstalled(tryExec) { return false }
        return true
    }

    /// Whether it's found by a search: each word of it is in the name,
    /// the untranslated name, the generic name, a keyword or the comment,
    /// ignoring case and accents. An empty search finds everything.
    func matches(search: String) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let fields = [name, untranslatedName, genericName ?? "", comment ?? ""] + keywords
        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
