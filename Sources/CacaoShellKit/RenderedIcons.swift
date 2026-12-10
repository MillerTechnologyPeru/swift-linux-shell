//
//  RenderedIcons.swift
//  CacaoShellKit
//
//  An icon a theme has only as an SVG, drawn to a PNG, which is what Cacao
//  draws. gdk-pixbuf does the drawing, through librsvg's loader, where the
//  system has them: they are opened when first needed and aren't linked,
//  so a system without them shows such an icon's placeholder as before.
//

import Foundation

enum RenderedIcons {

    /// An SVG file as a PNG file's contents, at most `pixels` wide and
    /// high, or nil when it can't be drawn.
    static func png(ofSVG path: String, pixels: Int) -> Data? {
        #if os(Linux)
        guard pixels > 0, let library else { return nil }
        guard let pixbuf = library.load(path, Int32(pixels), Int32(pixels), nil) else { return nil }
        defer { library.unref(pixbuf) }
        var buffer: UnsafeMutablePointer<CChar>?
        var count = 0
        guard library.save(pixbuf, &buffer, &count, "png", nil, nil, nil) != 0, let buffer else { return nil }
        defer { library.free(buffer) }
        return Data(bytes: buffer, count: count)
        #else
        return nil
        #endif
    }

    #if os(Linux)
    private struct Library: @unchecked Sendable {
        /// gdk_pixbuf_new_from_file_at_size: the file's picture, scaled to
        /// fit a width and height with its proportions kept.
        var load: @convention(c) (UnsafePointer<CChar>, Int32, Int32, UnsafeMutableRawPointer?) -> OpaquePointer?
        /// gdk_pixbuf_save_to_bufferv.
        var save: @convention(c) (
            OpaquePointer, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<Int>, UnsafePointer<CChar>,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
        ) -> Int32
        /// g_object_unref.
        var unref: @convention(c) (OpaquePointer) -> Void
        /// g_free.
        var free: @convention(c) (UnsafeMutableRawPointer?) -> Void
    }

    /// gdk-pixbuf, with GLib behind it, or nil where it isn't installed.
    private static let library: Library? = {
        guard let handle = dlopen("libgdk_pixbuf-2.0.so.0", RTLD_NOW | RTLD_LOCAL),
              let load = dlsym(handle, "gdk_pixbuf_new_from_file_at_size"),
              let save = dlsym(handle, "gdk_pixbuf_save_to_bufferv"),
              let unref = dlsym(handle, "g_object_unref"),
              let free = dlsym(handle, "g_free") else { return nil }
        return Library(
            load: unsafeBitCast(load, to: (@convention(c) (UnsafePointer<CChar>, Int32, Int32, UnsafeMutableRawPointer?) -> OpaquePointer?).self),
            save: unsafeBitCast(save, to: (@convention(c) (
                OpaquePointer, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<Int>, UnsafePointer<CChar>,
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Int32).self),
            unref: unsafeBitCast(unref, to: (@convention(c) (OpaquePointer) -> Void).self),
            free: unsafeBitCast(free, to: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)
        )
    }()
    #endif
}
