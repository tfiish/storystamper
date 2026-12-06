import CoreGraphics

/// What resolution an export is encoded at.
///
/// Instagram serves Stories at 1080 × 1920. Re-encoding a 4K source at 4K
/// therefore spends minutes of the user's time and hundreds of megabytes of
/// their upload on pixels the destination throws away, which is precisely the
/// kind of cost rule zero exists to refuse.
enum ExportResolutionChoice: String, CaseIterable, Identifiable, Sendable {
    /// Match the source exactly.
    case source
    /// Fit to the Story size, 1080 wide. Never upscales.
    case story

    var id: String { rawValue }

    /// The narrow side of the Story size, in pixels. Independent of
    /// `OverlayRenderer.referenceNarrowSide`, which is also 1080: changing
    /// this changes how many pixels an export has, never how large its text
    /// looks.
    private static let storyNarrowSide: CGFloat = 1080

    /// The choice as the Export button's menu and the File menu name it.
    var displayName: String {
        switch self {
        case .source: return "Original Quality"
        case .story: return "1080p"
        }
    }

    /// What the Export button says, so the size an export will use is read
    /// off the button that starts it rather than remembered from a menu.
    var exportTitle: String { "Export (\(displayName))" }

    /// One line under the choice in the Export button's menu: what picking it
    /// costs or saves. A menu item does not wrap, so this is the whole
    /// explanation and has to fit on a line.
    var detail: String {
        switch self {
        case .source: return "Slower, and a larger file to upload."
        case .story: return "Faster, and all Instagram shows. Never upscales."
        }
    }

    /// Scales proportionally so the narrow side is 1080, and stops there—a
    /// source already at or below 1080 is left alone rather than blown up.
    /// Both sides are rounded to even numbers, which H.264 requires.
    func outputSize(for source: CGSize) -> CGSize {
        guard case .story = self else { return source }
        let narrow = min(source.width, source.height)
        guard narrow > Self.storyNarrowSide else { return source }
        let factor = Self.storyNarrowSide / narrow
        return CGSize(
            width: (source.width * factor).roundedToEven,
            height: (source.height * factor).roundedToEven
        )
    }
}

private extension CGFloat {
    var roundedToEven: CGFloat {
        Swift.max(2, (self / 2).rounded() * 2)
    }
}
