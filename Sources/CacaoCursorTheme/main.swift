//
//  main.swift
//  CacaoCursorTheme
//
//  Makes the desktop's cursor theme from its drawings: an Xcursor file for
//  each cursor, drawn at every size a screen may ask for, with the links
//  for a cursor's other names.
//
//      CacaoCursorTheme <drawings> <theme>
//
//  <drawings> holds cursors.conf and an SVG for each cursor it lists, as
//  Data/cursors does. <theme> is the theme's folder, such as
//  ~/.local/share/icons/Cacao, and its name is the theme's name.
//

import CacaoDrawing
import Foundation

/// The cursor sizes drawn: the usual 24, and up to four times it for
/// scaled screens.
let sizes: [UInt32] = [24, 32, 48, 64, 96]

struct Failure: Error, CustomStringConvertible {

    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// A line of cursors.conf.
struct Cursor {

    var name: String

    /// The point that points, in the drawing's units.
    var hotspot: (x: Double, y: Double)

    var otherNames: [String]

    /// Reads a line, or `nil` for a blank line or a comment.
    init?(line: Substring, number: Int) throws {
        let fields = line.prefix { $0 != "#" }.split { $0 == " " || $0 == "\t" }
        guard let name = fields.first else { return nil }
        let hotspot = fields.dropFirst().first?.split(separator: ",").compactMap { Double($0) } ?? []
        guard hotspot.count == 2 else {
            throw Failure("cursors.conf line \(number): \(name) needs a hotspot written as x,y")
        }
        self.name = String(name)
        self.hotspot = (hotspot[0], hotspot[1])
        self.otherNames = fields.dropFirst(2).map(String.init)
    }
}

func run() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 3 else {
        throw Failure("usage: CacaoCursorTheme <drawings> <theme>")
    }
    let drawings = URL(fileURLWithPath: arguments[1], isDirectory: true)
    let theme = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let folder = theme.appendingPathComponent("cursors", isDirectory: true)
    let files = FileManager.default

    let list = try String(contentsOf: drawings.appendingPathComponent("cursors.conf"), encoding: .utf8)
    var cursors = [Cursor]()
    for (index, line) in list.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        if let cursor = try Cursor(line: line, number: index + 1) {
            cursors.append(cursor)
        }
    }
    guard !cursors.isEmpty else {
        throw Failure("cursors.conf lists no cursors")
    }

    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    for cursor in cursors {
        let source = drawings.appendingPathComponent(cursor.name + ".svg")
        guard let drawing = VectorDrawing(svg: try String(contentsOf: source, encoding: .utf8)) else {
            throw Failure("\(source.lastPathComponent) isn't a drawing this reads: paths with a solid fill")
        }
        let images = sizes.map { size in
            // The drawing's longer side is the cursor's size.
            let scale = Double(size) / max(drawing.width, drawing.height)
            let width = max(1, Int((drawing.width * scale).rounded()))
            let height = max(1, Int((drawing.height * scale).rounded()))
            return XCursorFile.Image(
                nominalSize: size,
                width: UInt32(width),
                height: UInt32(height),
                xHotspot: UInt32(min(max((cursor.hotspot.x * scale).rounded(), 0), Double(width - 1))),
                yHotspot: UInt32(min(max((cursor.hotspot.y * scale).rounded(), 0), Double(height - 1))),
                pixels: drawing.rasterized(width: width, height: height)
            )
        }
        let file = folder.appendingPathComponent(cursor.name)
        // A link from an earlier run would be written through.
        try? files.removeItem(at: file)
        try Data(XCursorFile(images: images).data).write(to: file)
        for name in cursor.otherNames {
            let link = folder.appendingPathComponent(name)
            try? files.removeItem(at: link)
            try files.createSymbolicLink(atPath: link.path, withDestinationPath: cursor.name)
        }
    }

    let name = theme.lastPathComponent
    let index = """
        [Icon Theme]
        Name=\(name)
        Comment=The Cacao desktop's cursors

        """
    try index.write(to: theme.appendingPathComponent("index.theme"), atomically: true, encoding: .utf8)
    let links = cursors.reduce(0) { $0 + $1.otherNames.count }
    print("\(name): \(cursors.count) cursors and \(links) other names, at sizes \(sizes.map(String.init).joined(separator: ", "))")
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("CacaoCursorTheme: \(error)\n".utf8))
    exit(1)
}
