import CoreGraphics

/// A rendered block paired with its normalized center, ready for compositing.
struct PlacedOverlay: Sendable {
    let overlay: RenderedOverlay
    let center: CGPoint
}
