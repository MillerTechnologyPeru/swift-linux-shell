//
//  DesktopClockTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

/// How the desktop writes the time, and the locales a session starts with.
@Suite struct DesktopClockTests {

    /// Tuesday, December 15, 2026, 13:05:09 in London.
    private let date = Date(timeIntervalSince1970: 1_797_339_909)

    private func clock(_ change: (inout DesktopOptions) -> Void = { _ in }) -> DesktopClock {
        var options = DesktopOptions()
        options[.region] = "en_US.UTF-8"
        change(&options)
        return DesktopClock(options: options, timeZone: TimeZone(identifier: "Europe/London"))
    }

    @Test func theMenuBarHasWhatWasChosen() {
        #expect(clock().menuBarTemplate == "EEE MMM d h:mm a")
        #expect(clock { $0[.clockFormat] = .twentyFourHour }.menuBarTemplate == "EEE MMM d H:mm")
        let short = clock {
            $0[.clockShowsWeekday] = false
            $0[.clockShowsDate] = false
            $0[.clockShowsSeconds] = true
        }
        #expect(short.menuBarTemplate == "h:mm:ss a")
        #expect(short.menuBarText(date).hasPrefix("1:05:09"))
    }

    @Test func theTimeIsInItsZoneAndRegion() {
        var clock = clock { $0[.clockFormat] = .twentyFourHour }
        #expect(clock.timeText(date) == "13:05")
        #expect(clock.dayText(date) == "Tuesday, December 15")
        clock.timeZone = TimeZone(identifier: "Asia/Tokyo")
        #expect(clock.timeText(date) == "22:05")
        clock.region = "de_DE.UTF-8"
        #expect(clock.dayText(date) == "Dienstag, 15. Dezember")
    }

    @Test func aSessionStartsWithWhatWasChosen() {
        var options = DesktopOptions()
        #expect(SessionLocale.environment(options: options).isEmpty)
        options[.language] = "fr_FR.UTF-8"
        #expect(SessionLocale.environment(options: options).map { $0.name + "=" + $0.value } == ["LANG=fr_FR.UTF-8"])
        options[.region] = "de_DE.UTF-8"
        #expect(SessionLocale.environment(options: options).count == 6)
        // Nothing but a name goes through the session's script.
        options[.language] = "x y"
        options[.region] = "$(reboot)"
        #expect(SessionLocale.environment(options: options).isEmpty)
    }

    @Test func theSessionsLocaleIsTheEnvironments() {
        #expect(SessionLocale.locale(region: "", environment: ["LANG": "es_ES.UTF-8"]).identifier == "es_ES")
        #expect(SessionLocale.locale(region: "", environment: ["LANG": "es_ES", "LC_TIME": "sv_SE"]).identifier == "sv_SE")
        #expect(SessionLocale.locale(region: "pt_BR", environment: ["LANG": "es_ES"]).identifier == "pt_BR")
        #expect(SessionLocale.locale(region: "", environment: ["LANG": "C.UTF-8"]) == .current)
    }
}
