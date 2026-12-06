//
//  XCursorFile.swift
//  CacaoDrawing
//

/// A cursor in the Xcursor file format, which the compositor and every
/// toolkit read cursor themes in: one image for each size the cursor is
/// drawn at.
public struct XCursorFile: Equatable, Sendable {

    public struct Image: Equatable, Sendable {

        /// The cursor size this image is for. The reader picks the image
        /// whose nominal size is nearest the size it wants.
        public var nominalSize: UInt32

        public var width: UInt32

        public var height: UInt32

        /// The pixel that points.
        public var xHotspot: UInt32

        public var yHotspot: UInt32

        /// The rows from the top, each pixel as premultiplied ARGB.
        public var pixels: [UInt32]

        public init(nominalSize: UInt32, width: UInt32, height: UInt32, xHotspot: UInt32, yHotspot: UInt32, pixels: [UInt32]) {
            self.nominalSize = nominalSize
            self.width = width
            self.height = height
            self.xHotspot = xHotspot
            self.yHotspot = yHotspot
            self.pixels = pixels
        }
    }

    public var images: [Image]

    public init(images: [Image]) {
        self.images = images
    }

    private static let magic: UInt32 = 0x7275_6358 // "Xcur"

    private static let fileHeaderSize: UInt32 = 16

    private static let fileVersion: UInt32 = 0x0001_0000

    private static let imageType: UInt32 = 0xFFFD_0002

    private static let imageHeaderSize: UInt32 = 36

    private static let imageVersion: UInt32 = 1

    /// The file's bytes. Every number is 32 bits, least significant byte
    /// first.
    public var data: [UInt8] {
        var data = [UInt8]()
        func append(_ value: UInt32) {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
            data.append(UInt8(truncatingIfNeeded: value >> 16))
            data.append(UInt8(truncatingIfNeeded: value >> 24))
        }
        append(Self.magic)
        append(Self.fileHeaderSize)
        append(Self.fileVersion)
        append(UInt32(images.count))
        // The table of contents: where each image is.
        var position = Self.fileHeaderSize + UInt32(images.count) * 12
        for image in images {
            append(Self.imageType)
            append(image.nominalSize)
            append(position)
            position += Self.imageHeaderSize + UInt32(image.pixels.count) * 4
        }
        for image in images {
            append(Self.imageHeaderSize)
            append(Self.imageType)
            append(image.nominalSize)
            append(Self.imageVersion)
            append(image.width)
            append(image.height)
            append(image.xHotspot)
            append(image.yHotspot)
            // No delay: the cursor isn't animated.
            append(0)
            image.pixels.forEach(append)
        }
        return data
    }

    /// Reads a file's images.
    ///
    /// - Returns: `nil` when the bytes aren't a cursor file.
    public init?(data: [UInt8]) {
        func number(at offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            return UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
        }
        guard number(at: 0) == Self.magic,
              let headerSize = number(at: 4),
              let count = number(at: 12),
              count < 0x1_0000
        else { return nil }
        var images = [Image]()
        for entry in 0 ..< Int(count) {
            let contents = Int(headerSize) + entry * 12
            guard let type = number(at: contents), let position = number(at: contents + 8) else { return nil }
            // Comments are the other kind of chunk.
            guard type == Self.imageType else { continue }
            let chunk = Int(position)
            guard let chunkHeader = number(at: chunk),
                  let nominalSize = number(at: chunk + 8),
                  let width = number(at: chunk + 16),
                  let height = number(at: chunk + 20),
                  let xHotspot = number(at: chunk + 24),
                  let yHotspot = number(at: chunk + 28),
                  width <= 0x7FFF, height <= 0x7FFF
            else { return nil }
            var pixels = [UInt32]()
            pixels.reserveCapacity(Int(width * height))
            for index in 0 ..< Int(width * height) {
                guard let pixel = number(at: chunk + Int(chunkHeader) + index * 4) else { return nil }
                pixels.append(pixel)
            }
            images.append(Image(nominalSize: nominalSize, width: width, height: height, xHotspot: xHotspot, yHotspot: yHotspot, pixels: pixels))
        }
        self.images = images
    }
}
