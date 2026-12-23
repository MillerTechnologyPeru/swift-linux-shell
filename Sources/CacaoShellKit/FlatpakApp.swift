//
//  FlatpakApp.swift
//  CacaoShellKit
//

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Finds which Flatpak a window comes from, and the desktop entry that goes
/// with it.
///
/// A toolkit that isn't told an `app_id` makes one up from the program's
/// name, so Luanti's window says `luanti.bin` and an old Nautilus's says
/// `nautilus`. The sandbox says which app it is whatever the window says.
public enum FlatpakApp {

    /// The Flatpak a process runs in, from the `.flatpak-info` at the root
    /// of its sandbox, or nil when it's in none.
    public static func id(ofProcess process: Int32) -> String? {
        guard process > 0 else { return nil }
        return info(atPath: "/proc/\(process)/root/.flatpak-info").flatMap(id(inInfo:))
    }

    /// The contents of a `.flatpak-info`. The app's own files are at the
    /// root of its sandbox, so nothing there may hold up the caller: only a
    /// regular file is read, and only the start of it.
    static func info(atPath path: String) -> String? {
        let file = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { _ = close(file) }
        var status = stat()
        guard fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { return nil }
        var bytes = [UInt8](repeating: 0, count: 65536)
        let count = read(file, &bytes, bytes.count)
        guard count > 0 else { return nil }
        return String(decoding: bytes[..<count], as: UTF8.self)
    }

    /// The `name` in the `[Application]` group.
    static func id(inInfo contents: String) -> String? {
        var group = ""
        for line in contents.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                group = String(line)
            } else if group == "[Application]", line.hasPrefix("name=") {
                let id = String(line.dropFirst("name=".count))
                return id.isEmpty || id.contains("/") ? nil : id
            }
        }
        return nil
    }

    /// The ID of the desktop entry for a window of a Flatpak: the one of
    /// its entries the window's `app_id` matches, as Neverputt's is beside
    /// Neverball's, or else the one named after the Flatpak. Nil when it
    /// has neither, and the window's `app_id` is all there is to go by.
    public static func desktopID(
        ofFlatpak flatpak: String,
        appID: String,
        in directories: [URL] = DesktopEntry.applicationDirectories()
    ) -> String? {
        let own = DesktopEntry.named(flatpak, in: directories)
        if let own, own.matches(appID: appID) {
            return own.id
        }
        // Flatpak only lets an app export entries that start with its ID.
        var others = Set<String>()
        for directory in directories {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for file in files where file.hasSuffix(".desktop") {
                let id = file.dropLast(".desktop".count)
                if id.hasPrefix(flatpak + ".") || id.hasPrefix(flatpak + "-") {
                    others.insert(String(id))
                }
            }
        }
        let matching = others.sorted().first {
            DesktopEntry.named($0, in: directories)?.matches(appID: appID) == true
        }
        return matching ?? own?.id
    }
}
