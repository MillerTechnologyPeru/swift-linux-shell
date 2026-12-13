//
//  DirectoryWatcher.swift
//  CacaoShellKit
//

import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Calls back when anything changes in some folders or the folders below
/// them, once things have been quiet for a moment: an install that writes
/// many files is one change.
///
/// A folder that doesn't exist yet, such as `~/.local/share/flatpak/exports/
/// share/applications` before the first Flatpak app, is watched through its
/// nearest parent that does, until it's made. A folder reached through a
/// link is watched where the link leads.
///
/// It's inotify, so only on Linux; elsewhere it never calls back.
public final class DirectoryWatcher: @unchecked Sendable {

    /// How long things stay quiet before the change is reported.
    public let delay: TimeInterval

    private let folders: [URL]

    private let changed: @Sendable () -> Void

    /// Where the watches are kept, and the change is waited out.
    private let queue = DispatchQueue(label: "org.pureswift.Cacao.DirectoryWatcher")

    private var pending: DispatchWorkItem?

    #if canImport(Glibc)
    private let descriptor: Int32

    /// Reads the events as they come, on the queue.
    private var source: DispatchSourceRead?

    /// What each watch is for: a folder, or a parent standing in for
    /// folders not made yet, where only the next names on their ways count.
    private enum Watch {
        case folder
        case parent(waitingFor: Set<String>)
    }

    private var watches = [Int32: Watch]()
    #endif

    /// Starts watching.
    ///
    /// - Parameters:
    ///   - folders: The folders, which needn't exist yet.
    ///   - delay: How long things stay quiet before `changed` is called.
    ///   - changed: Called on a queue of the watcher's after a change.
    public init(folders: [URL], delay: TimeInterval = 0.3, changed: @escaping @Sendable () -> Void) {
        self.folders = folders.map(\.standardizedFileURL)
        self.delay = delay
        self.changed = changed
        #if canImport(Glibc)
        descriptor = inotify_init1(Int32(IN_CLOEXEC | IN_NONBLOCK))
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.received(Self.read(self.descriptor))
        }
        source.setCancelHandler { [descriptor] in
            close(descriptor)
        }
        queue.sync {
            self.source = source
            rewatch()
        }
        source.resume()
        #endif
    }

    deinit {
        #if canImport(Glibc)
        source?.cancel()
        #endif
    }

    #if canImport(Glibc)

    /// The events of a change that count.
    private static let mask = UInt32(
        IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_CLOSE_WRITE | IN_ATTRIB | IN_DELETE_SELF | IN_MOVE_SELF
    )

    /// An event: the watch it's on, what happened, and the name in the
    /// folder it happened to.
    private struct Event {
        let watch: Int32
        let mask: UInt32
        let name: String
    }

    /// Reads the events waiting, without blocking.
    private static func read(_ descriptor: Int32) -> [Event] {
        let size = 64 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<inotify_event>.alignment)
        defer { buffer.deallocate() }
        var events = [Event]()
        while true {
            let count = Glibc.read(descriptor, buffer, size)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return events }
            var offset = 0
            let header = MemoryLayout<inotify_event>.size
            while offset + header <= count {
                let event = buffer.load(fromByteOffset: offset, as: inotify_event.self)
                let length = Int(event.len)
                var name = ""
                if length > 0 {
                    let start = buffer.advanced(by: offset + header).assumingMemoryBound(to: CChar.self)
                    name = String(cString: start)
                }
                events.append(Event(watch: event.wd, mask: event.mask, name: name))
                offset += header + length
            }
        }
    }

    /// Waits out the change the events are, if they're one. On the queue.
    private func received(_ events: [Event]) {
        let counts = events.contains { event in
            // A watch going away, as when rewatching, is no change.
            guard event.mask & UInt32(IN_IGNORED) == 0 else { return false }
            if event.mask & UInt32(IN_Q_OVERFLOW) != 0 { return true }
            switch watches[event.watch] {
            case .folder?:
                return true
            case .parent(let names)?:
                return names.contains(event.name)
            case nil:
                return false
            }
        }
        guard counts else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.rewatch()
            self.changed()
        }
        pending = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Watches the folders as they are now: each one and the folders below
    /// it, or its nearest parent.
    private func rewatch() {
        for watch in watches.keys {
            inotify_rm_watch(descriptor, watch)
        }
        watches.removeAll()
        let fileManager = FileManager.default
        for folder in folders {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                add(folder.path, as: .folder)
                let below = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
                while let url = below?.nextObject() as? URL {
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        add(url.path, as: .folder)
                    }
                }
                continue
            }
            // The nearest parent that's there, waiting for the next name.
            var waiting = folder
            var parent = folder.deletingLastPathComponent()
            while parent.path != "/" && !fileManager.fileExists(atPath: parent.path) {
                waiting = parent
                parent = parent.deletingLastPathComponent()
            }
            add(parent.path, as: .parent(waitingFor: [waiting.lastPathComponent]))
        }
    }

    /// Adds a watch, or joins it to the one already on the folder: a
    /// folder's own watch counts every change, and a parent waits for each
    /// name it's waiting for.
    private func add(_ path: String, as watch: Watch) {
        let id = inotify_add_watch(descriptor, path, Self.mask)
        guard id >= 0 else { return }
        switch (watches[id], watch) {
        case (.folder?, _):
            break
        case (.parent(let names)?, .parent(let more)):
            watches[id] = .parent(waitingFor: names.union(more))
        default:
            watches[id] = watch
        }
    }

    #endif
}
