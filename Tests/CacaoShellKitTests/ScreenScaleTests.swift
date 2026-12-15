//
//  ScreenScaleTests.swift
//  CacaoShellKitTests
//

import Testing
@testable import CacaoShellKit

@Suite struct ScreenScaleTests {

    /// The choices in 120ths, as the fractional scale protocol counts.
    private func choices(_ width: Int, _ height: Int) -> [Int] {
        ScreenScale.choices(pixelWidth: width, pixelHeight: height).map { Int(($0 * 120).rounded()) }
    }

    @Test func choicesDivideTheScreen() {
        #expect(choices(1920, 1080) == [120, 150, 160, 180, 200, 240])
        #expect(choices(2256, 1504) == [120, 160, 240, 320])
        #expect(choices(3840, 2160) == [120, 150, 160, 180, 200, 240, 300, 320, 360, 400, 450, 480])
        for (width, height) in [(1280, 800), (1920, 1200), (2256, 1504), (2560, 1600), (2880, 1800), (3840, 2160), (1080, 2340)] {
            for scale in ScreenScale.choices(pixelWidth: width, pixelHeight: height) {
                let points = (Double(width) / scale, Double(height) / scale)
                #expect(abs(points.0 - points.0.rounded()) < 1e-9 && abs(points.1 - points.1.rounded()) < 1e-9)
                #expect(points.0 * points.1 >= 360_000)
                // Told exactly by the fractional scale protocol.
                #expect(abs(scale * 120 - (scale * 120).rounded()) < 1e-9)
            }
        }
    }

    @Test func aSmallScreenHasOne() {
        #expect(ScreenScale.choices(pixelWidth: 1366, pixelHeight: 768) == [1])
        #expect(ScreenScale.choices(pixelWidth: 320, pixelHeight: 240) == [1])
    }

    /// A screen, and the scale mutter's own code gives it.
    struct Panel: Sendable {
        var pixels: [Int]
        var millimeters: [Int]
        /// In 120ths.
        var scale: Int
    }

    static let panels: [Panel] = [
        // 13.3" laptops.
        Panel(pixels: [1280, 800], millimeters: [286, 179], scale: 120),
        Panel(pixels: [1920, 1080], millimeters: [294, 165], scale: 150),
        Panel(pixels: [2560, 1600], millimeters: [286, 179], scale: 200),
        // 13.5", which 1.5 doesn't divide.
        Panel(pixels: [2256, 1504], millimeters: [285, 190], scale: 160),
        // 14" and 15.6".
        Panel(pixels: [2880, 1800], millimeters: [302, 189], scale: 200),
        Panel(pixels: [3840, 2160], millimeters: [344, 194], scale: 240),
        // Monitors, 24", 27" and 32".
        Panel(pixels: [1920, 1080], millimeters: [531, 299], scale: 120),
        Panel(pixels: [2560, 1440], millimeters: [597, 336], scale: 120),
        Panel(pixels: [3840, 2160], millimeters: [597, 336], scale: 180),
        Panel(pixels: [3840, 2160], millimeters: [698, 393], scale: 150),
        // A 55" television.
        Panel(pixels: [3840, 2160], millimeters: [1210, 680], scale: 120),
    ]

    @Test(arguments: panels) func automatic(panel: Panel) {
        let scale = ScreenScale.automatic(
            pixelWidth: panel.pixels[0], pixelHeight: panel.pixels[1],
            physicalWidth: panel.millimeters[0], physicalHeight: panel.millimeters[1]
        )
        #expect(Int((scale * 120).rounded()) == panel.scale)
    }

    @Test func aScreenOfNoSizeIsNotScaled() {
        // None given, or the shape in its place.
        for (width, height) in [(0, 0), (16, 9), (160, 90), (1600, 900)] {
            #expect(ScreenScale.automatic(pixelWidth: 3840, pixelHeight: 2160, physicalWidth: width, physicalHeight: height) == 1)
        }
    }

    @Test func findsTheChoiceAFloatIs() {
        #expect(ScreenScale.choice(Double(Float(4.0 / 3)), pixelWidth: 1920, pixelHeight: 1080) == 4.0 / 3)
        #expect(ScreenScale.choice(1.1, pixelWidth: 1920, pixelHeight: 1080) == nil)
    }
}
