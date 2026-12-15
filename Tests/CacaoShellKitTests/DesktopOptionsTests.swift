//
//  DesktopOptionsTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct DesktopOptionsTests {

    @Test func hasDefaultsUntilChanged() {
        var options = DesktopOptions()
        #expect(options[.eventSounds])
        #expect(options[.alertSound] == .chime)
        options[.alertSound] = .drop
        #expect(options[.alertSound] == .drop)
        #expect(options.portalValues["org.pureswift.cacao.sound"]?["alert"] == .string("drop"))
        options[.alertSound] = .chime
        #expect(options == DesktopOptions())
    }

    @Test func takesOnlyWhatAnOptionCanBe() {
        var options = DesktopOptions()
        let wrongType = options.take(.string("yes"), namespace: "org.gnome.desktop.sound", key: "event-sounds")
        #expect(!wrongType)
        let unknown = options.take(.string("bark"), namespace: "org.pureswift.cacao.sound", key: "alert")
        #expect(!unknown)
        let noSuchKey = options.take(.bool(true), namespace: "org.gnome.desktop.sound", key: "echo")
        #expect(!noSuchKey)
        #expect(options == DesktopOptions())
        let taken = options.take(.bool(false), namespace: "org.gnome.desktop.sound", key: "event-sounds")
        #expect(taken)
        #expect(!options[.eventSounds])
    }

    @Test func everyOptionIsSavedAndServedOnce() throws {
        let names = DesktopOptions.all.map { "\($0.namespace) \($0.key)" }
        #expect(Set(names).count == names.count)
        for option in DesktopOptions.all {
            #expect(option.accepts(option.defaultValue), "\(option.key)")
            // Nothing else serves it, or which of the two counts isn't sure.
            var settings = AppearanceSettings()
            let before = settings.portalValue(namespace: option.namespace, key: option.key)
            #expect(before == option.defaultValue, "\(option.key)")
            settings.options = DesktopOptions()
        }
    }

    @Test func isReadBackFromTheFile() throws {
        var settings = AppearanceSettings()
        settings.options[.louderThanFull] = true
        settings.options[.alertSound] = .hum
        let saved = try JSONEncoder().encode(settings)
        #expect(String(decoding: saved, as: UTF8.self).contains("\"allow-volume-above-100-percent\":true"))
        #expect(!String(decoding: saved, as: UTF8.self).contains("event-sounds"))
        #expect(try JSONDecoder().decode(AppearanceSettings.self, from: saved) == settings)
        // One from before there were any.
        #expect(try JSONDecoder().decode(AppearanceSettings.self, from: Data("{}".utf8)).options == DesktopOptions())
    }
}
