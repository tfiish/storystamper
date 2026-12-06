import AppKit
import SwiftUI

/// A color stored as sRGB components so it can round-trip through Codable,
/// SwiftUI's ColorPicker, and Core Graphics without drift.
struct RGBAColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let white = RGBAColor(red: 1, green: 1, blue: 1, alpha: 1)
    static let black = RGBAColor(red: 0, green: 0, blue: 0, alpha: 1)
    /// The two grays sit at even thirds between black and white (0x55, 0xAA).
    static let darkGray = RGBAColor(red: 1 / 3, green: 1 / 3, blue: 1 / 3, alpha: 1)
    static let lightGray = RGBAColor(red: 2 / 3, green: 2 / 3, blue: 2 / 3, alpha: 1)

    init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    func nsColor(alpha overrideAlpha: Double? = nil) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: overrideAlpha ?? alpha)
    }

    /// Rough perceptual luminance, used to pick a mark that stays legible on
    /// top of the color itself.
    var isLight: Bool {
        0.299 * red + 0.587 * green + 0.114 * blue > 0.6
    }

    /// Loose match, since a color that round-trips through NSColor and the
    /// system picker can come back a hair off its original components.
    func matches(_ other: RGBAColor) -> Bool {
        let tolerance = 0.01
        return abs(red - other.red) < tolerance
            && abs(green - other.green) < tolerance
            && abs(blue - other.blue) < tolerance
    }
}
