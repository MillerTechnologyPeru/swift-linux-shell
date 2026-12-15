//
//  SessionLocale.swift
//  CacaoShellKit
//

import Foundation

/// The user's language, and the region whose formats they use, as the C
/// library's locales: what the session is started with.
public enum SessionLocale {

    public static let regionNamespace = "org.gnome.system.locale"

    /// What the region is in. The language has the rest.
    static let regionVariables = ["LC_TIME", "LC_NUMERIC", "LC_MONETARY", "LC_MEASUREMENT", "LC_PAPER"]

    /// The environment's variables for what was chosen; none for what
    /// wasn't, which stays as the system has it.
    public static func environment(options: DesktopOptions) -> [(name: String, value: String)] {
        var variables: [(name: String, value: String)] = []
        let language = options[.language], region = options[.region]
        if isName(language) {
            variables.append(("LANG", language))
        }
        if isName(region) {
            variables += regionVariables.map { ($0, region) }
        }
        return variables
    }

    /// Whether text can be a locale's name. It goes through a shell script,
    /// so nothing else does.
    static func isName(_ text: String) -> Bool {
        !text.isEmpty && text.count < 64 && text.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "@"):
                true
            default:
                false
            }
        }
    }

    /// Foundation's locale for a region, or for the session's when it's
    /// empty: Foundation doesn't look at the C library's on Linux.
    public static func locale(
        region: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Locale {
        let names = [region] + ["LC_ALL", "LC_TIME", "LANG"].map { environment[$0] ?? "" }
        guard let name = names.first(where: { !$0.isEmpty }) else { return .current }
        let identifier = String(name.prefix { $0 != "." && $0 != "@" })
        return identifier == "C" || identifier == "POSIX" ? .current : Locale(identifier: identifier)
    }
}
