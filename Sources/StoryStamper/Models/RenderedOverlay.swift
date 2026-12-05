import CoreGraphics

/// A rasterized text block, drawn at the resolution of the frame it was
/// rendered for: the kept frame in the preview, the output in an export.
/// CGImage is immutable, so crossing actor boundaries is safe.
struct RenderedOverlay: @unchecked Sendable {
    let cgImage: CGImage
    /// Size of the block in that frame's pixels.
    let pixelSize: CGSize
}

/// A rendered block paired with its normalized center, ready for compositing.
struct PlacedOverlay: Sendable {
    let overlay: RenderedOverlay
    let center: CGPoint
}
