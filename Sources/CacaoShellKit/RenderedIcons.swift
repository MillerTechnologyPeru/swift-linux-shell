//
//  RenderedIcons.swift
//  CacaoShellKit
//
//  An icon a theme has only as an SVG, drawn to a PNG, which is what Cacao
//  draws. gdk-pixbuf does the drawing, through librsvg's loader, or else
//  plutosvg, where the system has them: they are opened when first needed
//  and aren't linked, so a system with neither shows such an icon's
//  placeholder as before.
//

import Foundation

enum RenderedIcons {

    /// An SVG file as a PNG file's contents, at most `pixels` wide and
    /// high, or nil when it can't be drawn.
    static func png(ofSVG path: String, pixels: Int) -> Data? {
        #if os(Linux)
        guard pixels > 0 else { return nil }
        return pixbufPNG(ofSVG: path, pixels: pixels) ?? plutoPNG(ofSVG: path, pixels: pixels)
        #else
        return nil
        #endif
    }

    #if os(Linux)
    /// Drawn by gdk-pixbuf, which can only where librsvg's loader is.
    private static func pixbufPNG(ofSVG path: String, pixels: Int) -> Data? {
        guard let library else { return nil }
        guard let pixbuf = library.load(path, Int32(pixels), Int32(pixels), nil) else { return nil }
        defer { library.unref(pixbuf) }
        var buffer: UnsafeMutablePointer<CChar>?
        var count = 0
        guard library.save(pixbuf, &buffer, &count, "png", nil, nil, nil) != 0, let buffer else { return nil }
        defer { library.free(buffer) }
        return Data(bytes: buffer, count: count)
    }

    /// Drawn by plutosvg, its longer side `pixels` long.
    private static func plutoPNG(ofSVG path: String, pixels: Int) -> Data? {
        guard let pluto else { return nil }
        guard let document = pluto.load(path, -1, -1) else { return nil }
        defer { pluto.destroyDocument(document) }
        let isWide = pluto.width(document) >= pluto.height(document)
        guard let surface = pluto.render(
            document, nil, isWide ? Int32(pixels) : -1, isWide ? -1 : Int32(pixels), nil, nil, nil
        ) else { return nil }
        defer { pluto.destroySurface(surface) }
        let output = PNGOutput()
        let closure = Unmanaged.passUnretained(output).toOpaque()
        let written = pluto.write(surface, { closure, data, size in
            guard let closure, let data, size > 0 else { return }
            Unmanaged<PNGOutput>.fromOpaque(closure).takeUnretainedValue()
                .data.append(data.assumingMemoryBound(to: UInt8.self), count: Int(size))
        }, closure)
        return written && !output.data.isEmpty ? output.data : nil
    }

    /// The PNG plutovg writes, a piece at a time.
    private final class PNGOutput {
        var data = Data()
    }

    #endif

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

    private struct Pluto: @unchecked Sendable {
        /// plutosvg_document_load_from_file.
        var load: @convention(c) (UnsafePointer<CChar>, Float, Float) -> OpaquePointer?
        /// plutosvg_document_get_width and plutosvg_document_get_height.
        var width: @convention(c) (OpaquePointer) -> Float
        var height: @convention(c) (OpaquePointer) -> Float
        /// plutosvg_document_render_to_surface: the whole document, one
        /// side as given and the other in proportion where it's -1.
        var render: @convention(c) (
            OpaquePointer, UnsafePointer<CChar>?, Int32, Int32,
            UnsafeRawPointer?, UnsafeRawPointer?, UnsafeMutableRawPointer?
        ) -> OpaquePointer?
        /// plutovg_surface_write_to_png_stream.
        var write: @convention(c) (
            OpaquePointer, @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32) -> Void,
            UnsafeMutableRawPointer?
        ) -> Bool
        /// plutosvg_document_destroy and plutovg_surface_destroy.
        var destroyDocument: @convention(c) (OpaquePointer) -> Void
        var destroySurface: @convention(c) (OpaquePointer) -> Void
    }

    /// plutosvg, with plutovg behind it, or nil where it isn't installed.
    private static let pluto: Pluto? = {
        guard let handle = dlopen("libplutosvg.so.0", RTLD_NOW | RTLD_LOCAL),
              let load = dlsym(handle, "plutosvg_document_load_from_file"),
              let width = dlsym(handle, "plutosvg_document_get_width"),
              let height = dlsym(handle, "plutosvg_document_get_height"),
              let render = dlsym(handle, "plutosvg_document_render_to_surface"),
              let write = dlsym(handle, "plutovg_surface_write_to_png_stream"),
              let destroyDocument = dlsym(handle, "plutosvg_document_destroy"),
              let destroySurface = dlsym(handle, "plutovg_surface_destroy") else { return nil }
        return Pluto(
            load: unsafeBitCast(load, to: (@convention(c) (UnsafePointer<CChar>, Float, Float) -> OpaquePointer?).self),
            width: unsafeBitCast(width, to: (@convention(c) (OpaquePointer) -> Float).self),
            height: unsafeBitCast(height, to: (@convention(c) (OpaquePointer) -> Float).self),
            render: unsafeBitCast(render, to: (@convention(c) (
                OpaquePointer, UnsafePointer<CChar>?, Int32, Int32,
                UnsafeRawPointer?, UnsafeRawPointer?, UnsafeMutableRawPointer?
            ) -> OpaquePointer?).self),
            write: unsafeBitCast(write, to: (@convention(c) (
                OpaquePointer, @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32) -> Void,
                UnsafeMutableRawPointer?
            ) -> Bool).self),
            destroyDocument: unsafeBitCast(destroyDocument, to: (@convention(c) (OpaquePointer) -> Void).self),
            destroySurface: unsafeBitCast(destroySurface, to: (@convention(c) (OpaquePointer) -> Void).self)
        )
    }()
    #endif
}
