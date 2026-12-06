import AppKit
import SwiftUI

/// Every presentation setting for the text overlay. Sizes are authored against
/// a 1080-wide frame and scaled to the frame being drawn at render time.
struct OverlayStyle: Codable, Hashable, Sendable {
    var font: FontChoice = .bold
    var fontSize: Double = 72
    var alignment: TextAlignmentChoice = .center
    var textColor: RGBAColor = .white
    /// A background at full opacity is what used to be the "solid" mode; off
    /// is what used to be "none".
    var backgroundEnabled: Bool = true
    var backgroundColor: RGBAColor = .black
    /// Opaque black under white text is the pairing that reads on any footage,
    /// so it is what a new install opens on; the slider is there to soften it.
    var backgroundOpacity: Double = 1
    var padding: Double = 20

    /// What the sliders allow. Here rather than in the view so a saved value
    /// is held to the same bounds on load: one saved by a build with wider
    /// bounds would otherwise render as saved while its slider sat pinned at
    /// an end.
    static let fontSizeRange: ClosedRange<Double> = 24...160
    /// Stops at 10% so "enabled" always means visible; removing the box is
    /// the Text Background checkbox's job.
    static let backgroundOpacityRange: ClosedRange<Double> = 0.1...1
    static let paddingRange: ClosedRange<Double> = 0...64

    init() {}

    /// Decoded leniently so settings saved by an older version keep whatever
    /// still applies instead of resetting wholesale.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = OverlayStyle()
        font = try container.decodeIfPresent(FontChoice.self, forKey: .font) ?? fallback.font
        fontSize = Self.clamp(
            try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? fallback.fontSize,
            to: Self.fontSizeRange
        )
        alignment = try container.decodeIfPresent(TextAlignmentChoice.self, forKey: .alignment) ?? fallback.alignment
        textColor = try container.decodeIfPresent(RGBAColor.self, forKey: .textColor) ?? fallback.textColor
        backgroundEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundEnabled) ?? fallback.backgroundEnabled
        backgroundColor = try container.decodeIfPresent(RGBAColor.self, forKey: .backgroundColor) ?? fallback.backgroundColor
        backgroundOpacity = Self.clamp(
            try container.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? fallback.backgroundOpacity,
            to: Self.backgroundOpacityRange
        )
        padding = Self.clamp(
            try container.decodeIfPresent(Double.self, forKey: .padding) ?? fallback.padding,
            to: Self.paddingRange
        )
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Whether everything that differs from `other` is set under Text
    /// Background—on or off, color, opacity, and padding—so an undo step can
    /// be named for the section the edit came from.
    func differsOnlyInBackground(from other: OverlayStyle) -> Bool {
        var aligned = self
        aligned.backgroundEnabled = other.backgroundEnabled
        aligned.backgroundColor = other.backgroundColor
        aligned.backgroundOpacity = other.backgroundOpacity
        aligned.padding = other.padding
        return aligned == other
    }
}
