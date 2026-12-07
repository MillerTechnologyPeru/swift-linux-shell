//
//  VolumeStatus.swift
//  CacaoMenuBar
//
//  The menu bar's volume view: the volume of the output sound plays from,
//  with a slider, from the sound server.
//

import CacaoSDL
import CacaoShellKit
import CVolume
import Foundation

/// The volume, as the sound server says, and changing it.
///
/// Without a sound server, or an output to play from, the view is empty.
@MainActor
final class Volume: ObservableObject {

    static let shared = Volume()

    @Published private(set) var state = VolumeState()

    private var client: OpaquePointer?

    private init() {
        var callbacks = CVLCallbacks()
        callbacks.changed = { _, available, volume, muted in
            // On the client's thread.
            let state = VolumeState(isAvailable: available, volume: volume, isMuted: muted)
            Task { @MainActor in
                Volume.shared.state = state
            }
        }
        client = cvl_client_connect(callbacks)
        if client == nil {
            print("[CacaoMenuBar] No sound server client, so no volume")
        }
    }

    /// Sets the volume, from 0 to 1. Turning it up from silence lets a
    /// muted output sound again, as moving a slider should.
    func setVolume(_ volume: Double) {
        guard let client, state.isAvailable else { return }
        // Shown at once; the sound server's answer follows.
        state.volume = min(max(volume, 0), 1)
        cvl_client_set_volume(client, volume)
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

/// The speaker, with more waves the louder it is. Clicking it shows the
/// volume slider and a switch for mute. Without a sound server it shows
/// nothing.
struct VolumeStatus: View {

    @ObservedObject var volume = Volume.shared

    @State private var isShowingSlider = false

    var body: some View {
        let state = volume.state
        if state.isAvailable {
            Button {
                isShowingSlider.toggle()
            } label: {
                Image(systemName: state.symbolName)
            }
            // In the bar's own color, as the other status views are.
            .buttonStyle(.plain)
            .popover(isPresented: $isShowingSlider) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.title)
                        .font(.system(size: 13))
                    HStack(spacing: 8) {
                        Image(systemName: "speaker")
                        Slider(value: Binding(
                            get: { volume.state.volume },
                            set: { volume.setVolume($0) }
                        ))
                        .frame(width: 180)
                        Image(systemName: "speaker.wave.3")
                    }
                    Toggle("Mute", isOn: Binding(
                        get: { volume.state.isMuted },
                        set: { volume.setMuted($0) }
                    ))
                }
            }
        }
    }
}
