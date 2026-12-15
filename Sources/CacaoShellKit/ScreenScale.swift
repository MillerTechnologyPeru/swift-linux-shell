//
//  ScreenScale.swift
//  CacaoShellKit
//

/// How many pixels there are to a point on a screen: which scales a screen
/// can have, and the one it starts with.
///
/// Both are chosen as GNOME's compositor, mutter, chooses them, so a screen
/// is the same size here as in GNOME and on GDM's login screen.
public enum ScreenScale {

    /// The scales a screen of a size in pixels can have, smallest first:
    /// from 1 to 4 by quarters, thirds and halves, those that divide it
    /// into whole points and leave room for a desktop.
    ///
    /// Each is a whole number of 120ths, as the fractional scale protocol
    /// tells apps, so what they draw is shown pixel for pixel.
    public static func choices(pixelWidth: Int, pixelHeight: Int) -> [Double] {
        var scales: [Double] = []
        for denominator in 1 ... 4 {
            for numerator in denominator ... denominator * 4 {
                guard (pixelWidth * denominator).isMultiple(of: numerator),
                      (pixelHeight * denominator).isMultiple(of: numerator),
                      (pixelWidth * denominator / numerator) * (pixelHeight * denominator / numerator) >= smallestArea
                else { continue }
                let scale = Double(numerator) / Double(denominator)
                if !scales.contains(scale) {
                    scales.append(scale)
                }
            }
        }
        return scales.isEmpty ? [1] : scales.sorted()
    }

    /// The scale for a screen nobody chose one for, from its size in pixels
    /// and in millimeters: the one that makes things nearest the size they
    /// are on a screen with 135 pixels to the inch, or with 110 on one
    /// large enough to be looked at from further away.
    ///
    /// It's 1 when the screen doesn't say its size, as a virtual machine's
    /// may not, or says the shape of it in its place, as some televisions
    /// and projectors do.
    public static func automatic(pixelWidth: Int, pixelHeight: Int, physicalWidth: Int, physicalHeight: Int) -> Double {
        guard physicalWidth > 0, physicalHeight > 0, pixelWidth > 0, pixelHeight > 0,
              !shapes.contains(where: { $0 == (physicalWidth, physicalHeight) })
        else { return 1 }
        let inches = diagonal(physicalWidth, physicalHeight) / 25.4
        let density = diagonal(pixelWidth, pixelHeight) / inches
        let perfect = density / (inches < 20 ? 135 : 110)
        return choices(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
            .min { abs($0 - perfect) < abs($1 - perfect) } ?? 1
    }

    /// The choice a scale is, as near as the window server's numbers are,
    /// or `nil` when it's none of them.
    public static func choice(_ scale: Double, pixelWidth: Int, pixelHeight: Int) -> Double? {
        choices(pixelWidth: pixelWidth, pixelHeight: pixelHeight).first { abs($0 - scale) < 0.001 }
    }

    /// The least a desktop fits on, in square points.
    private static let smallestArea = 600 * 600

    /// Shapes that are given as if they were sizes in millimeters.
    private static let shapes = [(1600, 900), (1600, 1000), (160, 90), (160, 100), (16, 9), (16, 10)]

    private static func diagonal(_ width: Int, _ height: Int) -> Double {
        Double(width * width + height * height).squareRoot()
    }
}
