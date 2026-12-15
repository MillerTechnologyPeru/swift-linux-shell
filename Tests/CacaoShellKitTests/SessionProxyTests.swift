//
//  SessionProxyTests.swift
//  CacaoShellKitTests
//

@testable import CacaoShellKit
import Testing

struct SessionProxyTests {

    private func lines(_ options: DesktopOptions) -> [String] {
        SessionProxy.environment(options: options).map { $0.name + "=" + $0.value }
    }

    @Test func noneUntilSet() {
        var options = DesktopOptions()
        #expect(lines(options).isEmpty)
        options[.proxyMode] = .manual
        #expect(lines(options).isEmpty)
        options[.httpProxyHost] = "proxy.example.com"
        #expect(lines(options) == [
            "http_proxy=http://proxy.example.com:8080/",
            "no_proxy=localhost,127.0.0.0/8,::1", "NO_PROXY=localhost,127.0.0.0/8,::1",
        ])
        options[.proxyMode] = SessionProxy.Mode.none
        #expect(lines(options).isEmpty)
    }

    @Test func eachKindHasItsOwn() {
        var options = DesktopOptions()
        options[.proxyMode] = .manual
        options[.httpsProxyHost] = "10.0.0.1"
        // Without a port it isn't one.
        #expect(lines(options).isEmpty)
        options[.httpsProxyPort] = 3128
        options[.socksProxyHost] = "fe80::1"
        options[.socksProxyPort] = 1080
        options[.proxyIgnoredHosts] = []
        #expect(lines(options) == [
            "https_proxy=http://10.0.0.1:3128/", "HTTPS_PROXY=http://10.0.0.1:3128/",
            "all_proxy=socks5h://[fe80::1]:1080/", "ALL_PROXY=socks5h://[fe80::1]:1080/",
        ])
    }

    @Test func nothingElseGetsThrough() {
        var options = DesktopOptions()
        options[.proxyMode] = .manual
        options[.httpProxyHost] = "a;rm -rf /"
        #expect(lines(options).isEmpty)
        options[.httpProxyHost] = "a\nLD_PRELOAD=b"
        #expect(lines(options).isEmpty)
        options[.httpProxyHost] = "a"
        options[.proxyIgnoredHosts] = ["b c", "*.example.com", "$HOME"]
        #expect(lines(options).last == "NO_PROXY=*.example.com")
    }
}
