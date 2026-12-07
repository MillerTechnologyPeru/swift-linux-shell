//
//  VolumeStateTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct VolumeStateTests {

    @Test func symbols() {
        #expect(VolumeState(isAvailable: true, volume: 0).symbolName == "speaker.slash")
        #expect(VolumeState(isAvailable: true, volume: 0.8, isMuted: true).symbolName == "speaker.slash")
        #expect(VolumeState(isAvailable: true, volume: 0.1).symbolName == "speaker.wave.1")
        #expect(VolumeState(isAvailable: true, volume: 0.5).symbolName == "speaker.wave.2")
        #expect(VolumeState(isAvailable: true, volume: 1).symbolName == "speaker.wave.3")
    }

    @Test func titles() {
        #expect(VolumeState(isAvailable: true, volume: 0.454).title == "Volume 45%")
        #expect(VolumeState(isAvailable: true, volume: 0.454, isMuted: true).title == "Muted")
        // Turned up past full elsewhere.
        #expect(VolumeState(isAvailable: true, volume: 1.5).percent == 100)
        #expect(VolumeState(isAvailable: true, volume: -1).volume == 0)
    }

    @Test func volumeKeysGoStepByStep() {
        var state = VolumeState(isAvailable: true, volume: 0)
        var presses = 0
        while state.volume < 1, presses < 100 {
            state.volume = state.stepped(up: true)
            presses += 1
        }
        #expect(presses == 16)
        #expect(state.stepped(up: true) == 1)
        while state.volume > 0, presses > 0 {
            state.volume = state.stepped(up: false)
            presses -= 1
        }
        #expect(presses == 0)
        #expect(state.stepped(up: false) == 0)
    }

    @Test func volumeKeysGoToTheNextStepFromBetween() {
        // A slider leaves the volume anywhere.
        let state = VolumeState(isAvailable: true, volume: 0.40)
        #expect(state.stepped(up: true) == 0.4375)
        #expect(state.stepped(up: false) == 0.375)
        // What the sound server gives back for a step isn't exactly it.
        let nearly = VolumeState(isAvailable: true, volume: 0.49999)
        #expect(nearly.stepped(up: true) == 0.5625)
        #expect(nearly.stepped(up: false) == 0.4375)
    }
}
