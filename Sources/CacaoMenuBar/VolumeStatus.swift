//
//  VolumeStatus.swift
//  CacaoMenuBar
//
//  The volume of the output sound plays from, from the sound server, for
//  Control Center and the keyboard's keys.
//

import CacaoSDL
import CacaoShellKit
import CVolume
import Foundation

/// The volume, as the sound server says, and changing it.
///
/// Without a sound server, or an output to play from, there's none to show.
@MainActor
final class Volume: ObservableObject {

    static let shared = Volume()

    @Published private(set) var state = VolumeState()

    private var client: OpaquePointer?

    /// What the sound server said last, which may be past the limit.
    private var heard: (isAvailable: Bool, volume: Double, isMuted: Bool) = (false, 0, false)

    private var options = DesktopOptions()

    private init() {
        var callbacks = CVLCallbacks()
        callbacks.changed = { _, available, volume, muted in
            // On the client's thread.
            Task { @MainActor in
                let shared = Volume.shared
                shared.heard = (available, volume, muted)
                shared.show()
            }
        }
        client = cvl_client_connect(callbacks)
        if client == nil {
            print("[CacaoMenuBar] No sound server client, so no volume")
        }
        Task { [weak self] in
            var isFirst = true
            for await options in DesktopOptions.follow("org.gnome.desktop.sound", "org.pureswift.cacao.sound") {
                guard let self else { return }
                let old = self.options
                self.options = options
                self.show()
                // Choosing one in Settings plays it.
                if !isFirst, old[.alertSound] != options[.alertSound] {
                    self.playAlert()
                }
                isFirst = false
            }
        }
    }

    private func show() {
        state = VolumeState(
            isAvailable: heard.isAvailable, volume: heard.volume, isMuted: heard.isMuted,
            limit: options[.louderThanFull] ? VolumeState.louderLimit : 1
        )
    }

    /// Plays the alert sound chosen, unless the settings have none played.
    func playAlert() {
        guard let client, options[.eventSounds] else { return }
        let sound: CVLAlert = switch options[.alertSound] {
        case .chime: CVLAlertChime
        case .drop: CVLAlertDrop
        case .click: CVLAlertClick
        case .hum: CVLAlertHum
        }
        cvl_client_play_alert(client, sound)
    }

    /// Sets the volume, from 0 to its limit. Turning it up from silence lets a
    /// muted output sound again, as moving a slider should.
    func setVolume(_ volume: Double) {
        guard let client, state.isAvailable else { return }
        // Shown at once; the sound server's answer follows.
        state.volume = min(max(volume, 0), state.limit)
        cvl_client_set_volume(client, state.volume)
        if state.isMuted, volume > 0 {
            setMuted(false)
        }
    }

    func setMuted(_ muted: Bool) {
        guard let client, state.isAvailable else { return }
        state.isMuted = muted
        cvl_client_set_muted(client, muted)
    }

    func toggleMute() {
        setMuted(!state.isMuted)
    }

    /// A press of a volume key.
    func step(up: Bool) {
        setVolume(state.stepped(up: up))
    }
}
