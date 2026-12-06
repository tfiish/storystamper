import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Renders the Story text blocks with Core Graphics, at whatever frame size it
/// is handed: the kept frame's for the preview, the output's for the export.
/// The two share this code and its placement math rather than one bitmap, and
/// stay in step because sizes scale with the frame's narrow side.
enum OverlayRenderer {
    /// The text block may occupy at most this fraction of the frame's width.
    static let maxWidthFraction: CGFloat = 0.92
    /// Style sizes are authored against a 1080-wide frame and scaled to the
    /// frame being drawn, so "size 72" looks the same on 1080p and 4K footage
    /// instead of rendering half as large on the latter.
    ///
    /// A unit for text sizes, not a resolution. It is 1080 for the same reason
    /// the Story size is, and is deliberately independent of it: text is a
    /// fixed share of the frame, so it looks the same in the preview, in a
    /// 1080p export, and in an Original Quality one. The export size changes
    /// how many pixels there are, never how the text looks.
    static let referenceNarrowSide: CGFloat = 1080
    /// Extra transparent margin around the text so glyphs never clip at the
    /// bitmap edge; visually part of the padding.
    private static let bleed: CGFloat = 6
    /// The background box's corner radius tracks its padding, held between
    /// bounds that stop a small box looking like a pill and a large one
    /// looking square. Video pixels, so deliberately not `Radius`. The ratio
    /// is set so the corner survives the preview's downscale—a third of the
    /// frame's width—where a radius tuned at full resolution reads as square.
    private static let cornerRadiusRatio: CGFloat = 0.9
    private static let minCornerRadius: CGFloat = 6
    private static let maxCornerRadius: CGFloat = 24
    /// The shadow behind unboxed text. Video pixels rather than app chrome, so
    /// deliberately not `Opacity.scrim`—but named here for the same reason
    /// every other number in this file is, rather than sitting inline.
    private static let shadowAlpha: CGFloat = 0.45
    /// Blur as a fraction of the type size, so the shadow scales with the text
    /// instead of turning into a halo on large sizes.
    private static let shadowBlurRatio: CGFloat = 0.1

    // MARK: - Text block

    static func renderBlock(text: String, style: OverlayStyle, frameSize: CGSize) -> RenderedOverlay? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, frameSize.width > 0, frameSize.height > 0 else { return nil }

        let style = scaled(style, for: frameSize)
        let attributed = attributedString(text: text, style: style)
        let inset = contentInset(for: style)
        let maxTextWidth = max(frameSize.width * maxWidthFraction - 2 * inset, style.fontSize)

        let bounds = attributed.boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin]
        )
        let textSize = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        guard textSize.width > 0, textSize.height > 0 else { return nil }

        let blockSize = CGSize(width: textSize.width + 2 * inset, height: textSize.height + 2 * inset)
        guard let context = makeContext(size: blockSize) else { return nil }

        // Flip into a top-left origin so AppKit string drawing lays out naturally.
        context.translateBy(x: 0, y: blockSize.height)
        context.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }

        if style.backgroundEnabled {
            let alpha = style.backgroundOpacity
            let radius = cornerRadius(for: style, blockSize: blockSize)
            let path = NSBezierPath(
                roundedRect: CGRect(origin: .zero, size: blockSize),
                xRadius: radius,
                yRadius: radius
            )
            style.backgroundColor.nsColor(alpha: alpha).setFill()
            path.fill()
        }

        attributed.draw(
            with: CGRect(x: inset, y: inset, width: textSize.width, height: textSize.height),
            options: [.usesLineFragmentOrigin]
        )

        guard let image = context.makeImage() else { return nil }
        return RenderedOverlay(cgImage: image, pixelSize: blockSize)
    }

    static func attributedString(text: String, style: OverlayStyle) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment.nsAlignment
        paragraph.lineBreakMode = .byWordWrapping

        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.font.nsFont(size: style.fontSize),
            .foregroundColor: style.textColor.nsColor(alpha: 1),
            .paragraphStyle: paragraph,
        ]

        // Without a background box, a soft shadow keeps text legible on
        // bright footage—mirroring how Instagram treats bare Story text.
        if !style.backgroundEnabled {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(shadowAlpha)
            shadow.shadowBlurRadius = style.fontSize * shadowBlurRatio
            shadow.shadowOffset = .zero
            attributes[.shadow] = shadow
        }

        return NSAttributedString(string: text, attributes: attributes)
    }

    // MARK: - Placement

    /// Clamps a normalized center so the block stays fully inside the canvas.
    /// Blocks wider or taller than the canvas center themselves on that axis.
    static func clampedCenter(_ center: CGPoint, blockSize: CGSize, frameSize: CGSize) -> CGPoint {
        guard frameSize.width > 0, frameSize.height > 0 else { return center }
        let halfW = blockSize.width / 2 / frameSize.width
        let halfH = blockSize.height / 2 / frameSize.height
        let x = halfW >= 0.5 ? 0.5 : min(max(center.x, halfW), 1 - halfW)
        let y = halfH >= 0.5 ? 0.5 : min(max(center.y, halfH), 1 - halfH)
        return CGPoint(x: x, y: y)
    }

    /// The block's frame in top-left-origin pixel coordinates of the frame.
    static func blockRect(blockSize: CGSize, frameSize: CGSize, normalizedCenter: CGPoint) -> CGRect {
        let center = clampedCenter(normalizedCenter, blockSize: blockSize, frameSize: frameSize)
        return CGRect(
            x: center.x * frameSize.width - blockSize.width / 2,
            y: center.y * frameSize.height - blockSize.height / 2,
            width: blockSize.width,
            height: blockSize.height
        )
    }

    // MARK: - Export canvas

    /// Composites every block onto one transparent canvas the frame's full size,
    /// ready for FFmpeg to overlay at (0, 0) with no coordinate math on its
    /// side. Blocks draw in array order, so later blocks sit on top.
    static func renderFullCanvas(overlays: [PlacedOverlay], frameSize: CGSize) -> CGImage? {
        guard let context = makeContext(size: frameSize) else { return nil }
        context.interpolationQuality = .high
        for placed in overlays {
            let rect = blockRect(blockSize: placed.overlay.pixelSize, frameSize: frameSize, normalizedCenter: placed.center)
            // Convert the top-left-origin rect into Core Graphics' bottom-left origin.
            let cgRect = CGRect(
                x: rect.minX,
                y: frameSize.height - rect.maxY,
                width: rect.width,
                height: rect.height
            )
            context.draw(placed.overlay.cgImage, in: cgRect)
        }
        return context.makeImage()
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError.overlayRenderFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.overlayRenderFailed
        }
    }

    // MARK: - Private helpers

    /// Converts authored sizes into pixels for a frame of this size.
    private static func scaled(_ style: OverlayStyle, for frameSize: CGSize) -> OverlayStyle {
        let factor = min(frameSize.width, frameSize.height) / referenceNarrowSide
        guard factor > 0, factor != 1 else { return style }
        var result = style
        result.fontSize = style.fontSize * factor
        result.padding = style.padding * factor
        return result
    }

    private static func contentInset(for style: OverlayStyle) -> CGFloat {
        style.backgroundEnabled ? style.padding + bleed : bleed
    }

    private static func cornerRadius(for style: OverlayStyle, blockSize: CGSize) -> CGFloat {
        let base = min(max(style.padding * cornerRadiusRatio, minCornerRadius), maxCornerRadius)
        return min(base, min(blockSize.width, blockSize.height) / 2)
    }

    private static func makeContext(size: CGSize) -> CGContext? {
        let width = Int(ceil(size.width))
        let height = Int(ceil(size.height))
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
