//
//  SessionProxy.swift
//  CacaoShellKit
//

/// What stands between apps and the network: GNOME's proxy settings, as
/// the environment variables that curl, GLib and most else go by.
public enum SessionProxy {

    public static let namespace = "org.gnome.system.proxy"

    /// How a proxy's found. There's no variable for a script that finds
    /// one, so `auto` is as good as none.
    public enum Mode: String, Sendable, DesktopOptionValue {
        case none
        case manual
        case auto
    }

    /// The variables for the proxies set, in lowercase and, for programs
    /// that only look for that, uppercase. `http_proxy` has only the one: a
    /// web server would take another from a request's header.
    public static func environment(options: DesktopOptions) -> [(name: String, value: String)] {
        guard options[.proxyMode] == .manual else { return [] }
        var variables: [(name: String, value: String)] = []
        func add(_ name: String, _ value: String) {
            variables.append((name, value))
            if name != "http_proxy" {
                variables.append((name.uppercased(), value))
            }
        }
        if let address = address(options[.httpProxyHost], options[.httpProxyPort]) {
            add("http_proxy", "http://\(address)/")
        }
        // A proxy for secure pages is spoken to as any other is.
        if let address = address(options[.httpsProxyHost], options[.httpsProxyPort]) {
            add("https_proxy", "http://\(address)/")
        }
        // The proxy looks names up, so nobody here learns them.
        if let address = address(options[.socksProxyHost], options[.socksProxyPort]) {
            add("all_proxy", "socks5h://\(address)/")
        }
        guard !variables.isEmpty else { return [] }
        let ignored = options[.proxyIgnoredHosts].filter(isHost)
        if !ignored.isEmpty {
            add("no_proxy", ignored.joined(separator: ","))
        }
        return variables
    }

    private static func address(_ host: String, _ port: Int32) -> String? {
        guard isHost(host), !host.contains("/"), (1...65535).contains(port) else { return nil }
        let isBare = host.contains(":") && !host.hasPrefix("[")
        return (isBare ? "[\(host)]" : host) + ":\(port)"
    }

    /// Whether text can be a host, an address or a range of them, and so
    /// nothing else.
    static func isHost(_ text: String) -> Bool {
        !text.isEmpty && text.count < 256 && text.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                true
            default:
                "-._:/[]*".utf8.contains(byte)
            }
        }
    }
}

public extension DesktopOption<SessionProxy.Mode> {

    static let proxyMode = DesktopOption(SessionProxy.namespace, "mode", default: .none)
}

public extension DesktopOption<String> {

    static let httpProxyHost = DesktopOption(SessionProxy.namespace + ".http", "host", default: "")

    static let httpsProxyHost = DesktopOption(SessionProxy.namespace + ".https", "host", default: "")

    static let socksProxyHost = DesktopOption(SessionProxy.namespace + ".socks", "host", default: "")
}

public extension DesktopOption<Int32> {

    static let httpProxyPort = DesktopOption(SessionProxy.namespace + ".http", "port", default: 8080)

    static let httpsProxyPort = DesktopOption(SessionProxy.namespace + ".https", "port", default: 0)

    static let socksProxyPort = DesktopOption(SessionProxy.namespace + ".socks", "port", default: 0)
}

public extension DesktopOption<[String]> {

    /// What's reached without a proxy.
    static let proxyIgnoredHosts = DesktopOption(SessionProxy.namespace, "ignore-hosts", default: ["localhost", "127.0.0.0/8", "::1"])
}
