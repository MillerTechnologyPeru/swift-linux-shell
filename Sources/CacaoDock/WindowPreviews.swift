//
//  WindowPreviews.swift
//  CacaoDock
//

import CacaoSDL
import Foundation
#if os(Linux)
import CDockClient
#endif

/// Pictures of the minimized windows, which the dock shows in their place.
///
/// The compositor draws them, over the private dock protocol
/// (`Protocols/cacao-dock-unstable-v1.xml`). A picture names its window by
/// the window's handle in the window list, so the protocol is bound a
/// second time, on the window list's connection, and `RunningWindows` says
/// when that connection has been read. Under a compositor without the
/// protocol, such as sway, there are no pictures.
@MainActor
final class WindowPreviews: ObservableObject {

    static let shared = WindowPreviews()

    /// The longer side of a picture, in pixels: twice what the dock shows
    /// it at, for a screen scaled by two.
    static let size: Int32 = 96

    /// The pictures there are, by window.
    @Published private(set) var images = [UInt32: Image]()

    /// The windows a picture has been asked for, and not yet come.
    private var pending = Set<UInt32>()

    /// The windows the compositor couldn't draw, so they're asked for once.
    private var failed = Set<UInt32>()

    #if os(Linux)
    private var client: OpaquePointer?

    /// Whether the compositor was asked, so a missing manager is asked
    /// once.
    private var didConnect = false
    #endif

    private init() {}

    /// The open windows changed: asks for a picture of each minimized
    /// window that has none, and forgets those of windows no longer
    /// minimized, since they'll have changed by the next time.
    func follow(_ windows: [RunningWindow]) {
        let minimized = Set(windows.filter(\.isMinimized).map(\.id))
        for id in images.keys where !minimized.contains(id) {
            images[id] = nil
        }
        failed.formIntersection(minimized)
        #if os(Linux)
        for id in minimized where images[id] == nil && !pending.contains(id) && !failed.contains(id) {
            request(id)
        }
        #endif
    }

    #if os(Linux)
    /// The window list's connection was read: calls back for the pictures
    /// that came.
    func dispatch() {
        if let client {
            cdc_client_dispatch(client)
        }
    }

    /// The window list's connection is closing.
    func disconnect() {
        if let client {
            cdc_client_destroy(client)
        }
        client = nil
        didConnect = false
        images = [:]
        pending = []
        failed = []
    }

    private func request(_ id: UInt32) {
        guard let client = connect(), let handle = RunningWindows.shared.handle(of: id) else { return }
        pending.insert(id)
        // The callback is called once, with the picture or without.
        let context = Unmanaged.passRetained(Request(id: id)).toOpaque()
        cdc_client_get_preview(client, handle, Self.size, Self.size, { context, pixels, width, height, stride in
            guard let context else { return }
            let request = Unmanaged<Request>.fromOpaque(context).takeRetainedValue()
            var image: Image?
            if let pixels, width > 0, height > 0, stride >= width * 4 {
                let data = Data(bytes: pixels, count: Int(stride) * Int(height))
                image = Image(pixels: data, width: Int(width), height: Int(height), bytesPerRow: Int(stride))
            }
            // Called from `cdc_client_dispatch`, on the main thread.
            MainActor.assumeIsolated {
                WindowPreviews.shared.finish(request.id, image: image)
            }
        }, context)
    }

    private func finish(_ id: UInt32, image: Image?) {
        guard pending.remove(id) != nil else { return }
        if let image {
            images[id] = image
        } else {
            failed.insert(id)
        }
    }

    private func connect() -> OpaquePointer? {
        if !didConnect, let display = RunningWindows.shared.display {
            didConnect = true
            client = cdc_client_create(display)
        }
        return client
    }

    private final class Request {

        let id: UInt32

        init(id: UInt32) {
            self.id = id
        }
    }
    #endif
}
