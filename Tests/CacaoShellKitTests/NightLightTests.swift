//
//  NightLightTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct NightLightTests {

    private let utc = TimeZone(identifier: "UTC")!

    /// A time on 21 June 2026, in UTC.
    private func june(_ hour: Double) -> Date {
        Date(timeIntervalSince1970: 1_782_000_000 + hour * 3600)
    }

    @Test func isOnBetweenTwoTimes() {
        let night = NightLight(isOn: true, temperature: 3500, isAutomatic: false, start: 20, end: 6)
        #expect(night.strength(at: june(12), in: utc) == 0)
        #expect(night.strength(at: june(20), in: utc) == 0)
        #expect(abs(night.strength(at: june(20.25), in: utc) - 0.5) < 0.001)
        #expect(night.strength(at: june(23), in: utc) == 1)
        #expect(night.strength(at: june(3), in: utc) == 1)
        #expect(abs(night.strength(at: june(5.75), in: utc) - 0.5) < 0.001)
        #expect(night.strength(at: june(6), in: utc) == 0)
        #expect(night.temperature(at: june(23), in: utc) == 3500)
        #expect(night.temperature(at: june(12), in: utc) == NightLight.daylight)
        // In the hours of the place it is.
        #expect(night.strength(at: june(12), in: TimeZone(secondsFromGMT: 12 * 3600)!) == 1)
        var off = night
        off.isOn = false
        #expect(off.strength(at: june(23), in: utc) == 0)
    }

    @Test func followsTheSun() throws {
        // London at midsummer: 4:43 to 21:21, an hour ahead of UTC.
        let london = NightLight.Place(latitude: 51.5, longitude: -0.126)
        let summer = TimeZone(secondsFromGMT: 3600)!
        guard case let .rises(sunrise, sets: sunset) = london.sun(on: june(12), in: summer) else {
            Issue.record("The sun doesn't rise")
            return
        }
        #expect(abs(sunrise - 4.72) < 0.1)
        #expect(abs(sunset - 21.36) < 0.1)
        let night = NightLight(isOn: true)
        #expect(night.strength(at: june(12), in: summer, place: london) == 0)
        #expect(night.strength(at: june(22), in: summer, place: london) == 1)
        // Where it doesn't set, and where it doesn't rise.
        #expect(night.strength(at: june(0), in: utc, place: .init(latitude: 70, longitude: 20)) == 0)
        #expect(night.strength(at: june(12), in: utc, place: .init(latitude: -70, longitude: 0)) == 1)
    }

    @Test func aTimeZoneIsSomewhere() {
        let table = "# comment\nES\t+4024-00341\tEurope/Madrid\tSpain (mainland)\nKE\t-0117+03649\tAfrica/Nairobi\nUS\t+340308-1181434\tAmerica/Los_Angeles\tPacific\n"
        let madrid = NightLight.Place("Europe/Madrid", in: table)
        #expect(abs((madrid?.latitude ?? 0) - 40.4) < 0.01)
        #expect(abs((madrid?.longitude ?? 0) + 3.683) < 0.01)
        #expect(abs((NightLight.Place("Africa/Nairobi", in: table)?.latitude ?? 0) + 1.283) < 0.01)
        #expect(abs((NightLight.Place("America/Los_Angeles", in: table)?.longitude ?? 0) + 118.243) < 0.01)
        #expect(NightLight.Place("Europe/Nowhere", in: table) == nil)
        // One that isn't listed is where its noon is.
        let place = NightLight.Place(TimeZone(secondsFromGMT: -5 * 3600)!, zones: [])
        #expect(place == NightLight.Place(latitude: 0, longitude: -75))
    }

    @Test func isWarmerTheLowerItIs() {
        #expect(NightLight.tint(6500) == (1, 1, 1))
        let evening = NightLight.tint(4000)
        let night = NightLight.tint(2700)
        #expect(evening.red == 1 && night.red == 1)
        #expect(1 > evening.green && evening.green > night.green)
        #expect(evening.green > evening.blue && night.green > night.blue)
        #expect(evening.blue > night.blue && night.blue > 0)
    }

    @Test func isReadFromTheSettings() {
        var options = DesktopOptions()
        #expect(NightLight(options) == NightLight())
        options[.nightLight] = true
        options[.nightLightTemperature] = 100
        options[.nightLightFollowsSun] = false
        options[.nightLightStart] = 22.5
        let night = NightLight(options)
        #expect(night.isOn && !night.isAutomatic)
        #expect(night.start == 22.5)
        // Nothing glows that little.
        #expect(night.temperature == 1000)
    }

    @Test func theWindowServerReadsIt() {
        var settings = WindowServerSettings()
        #expect(WindowServerSettings.keys.contains { $0.namespace == NightLight.namespace && $0.key == "night-light-enabled" })
        #expect(settings.take(.bool(true), namespace: NightLight.namespace, key: "night-light-enabled") == .options)
        #expect(settings.options[.nightLight])
        #expect(settings.take(.bool(true), namespace: NightLight.namespace, key: "color") == nil)
    }
}
