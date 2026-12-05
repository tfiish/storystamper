import CoreGraphics

/// Which shape of the source is kept.
enum FrameAspect: String, CaseIterable, Identifiable, Sendable {
    /// The whole source frame, whatever shape it is.
    case original
    /// A 9:16 slice at full height, which is the shape Instagram shows a Story in.
    case story

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .original: return "Original"
        case .story: return "Story (9:16)"
        }
    }

    var symbolName: String {
        switch self {
        case .original: return "rectangle"
        case .story: return "rectangle.portrait"
        }
    }
}

/// Which part of the source frame is exported, and the one place that math
/// lives. The preview shades everything outside `cropRect`, the renderer
/// sizes text against it, and the exporter hands it to FFmpeg, so the three
/// cannot disagree about where the frame is.
///
/// This is a crop and nothing more: one fixed slice for the whole clip, no
/// movement, no zoom. It exists because a landscape clip is not a Story until
/// it is vertical—see the scope note in DEVELOPING.md before growing it.
struct Framing: Equatable, Sendable {
    var aspect: FrameAspect = .original
    /// Where the slice sits across the source: 0 is hard left, 1 is hard
    /// right. Normalized, like block centers, so it means the same thing at
    /// any resolution.
    var position: Double = Framing.centered

    static let centered: Double = 0.5
    static let positionRange: ClosedRange<Double> = 0...1

    /// Width over height of a Story.
    private static let storyAspect: CGFloat = 9.0 / 16.0
    /// A source has to be wider than a Story by at least this many pixels
    /// before there is a slice worth choosing.
    private static let minimumTrim: CGFloat = 2

    /// A landscape clip opens on the Story slice, centered, because that is
    /// what it needs to become. Anything upright opens whole: a 4:5 portrait
    /// *can* be trimmed to 9:16, but nobody dropping one in asked for that.
    static func initial(for source: CGSize) -> Framing {
        Framing(aspect: source.width > source.height ? .story : .original)
    }

    /// Whether choosing the Story frame would change anything for this source.
    static func canCrop(_ source: CGSize) -> Bool {
        guard source.width > 0, source.height > 0 else { return false }
        return source.width - storyWidth(forHeight: source.height) >= minimumTrim
    }

    /// The kept region in upright source pixels, origin at the top left—the
    /// coordinate space FFmpeg's crop filter works in once it has applied any
    /// rotation metadata.
    func cropRect(in source: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: source)
        guard aspect == .story, Self.canCrop(source) else { return whole }
        let width = Self.storyWidth(forHeight: source.height)
        let clamped = min(max(position, Self.positionRange.lowerBound), Self.positionRange.upperBound)
        let x = ((source.width - width) * clamped).rounded()
        return CGRect(x: x, y: 0, width: width, height: source.height)
    }

    /// The size of what is kept: the frame blocks are placed in, and text is
    /// scaled against.
    func frameSize(for source: CGSize) -> CGSize {
        cropRect(in: source).size
    }

    /// Whether this framing trims anything off the source: the one test for
    /// whether an export crops, asked by the project, the exporter, and the
    /// smoke test alike.
    func crops(_ source: CGSize) -> Bool {
        cropRect(in: source).size != source
    }

    /// `cropRect` as fractions of the source, for a preview that draws the
    /// source at some other size entirely.
    func unitRect(in source: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let rect = cropRect(in: source)
        return CGRect(
            x: rect.minX / source.width,
            y: rect.minY / source.height,
            width: rect.width / source.width,
            height: rect.height / source.height
        )
    }

    /// Rounded to a whole pixel rather than to an even one. A 2160-high
    /// source wants a 1215-wide slice, and keeping that exact is what lets
    /// the Story resolution land on 1080 × 1920 instead of two pixels short.
    /// The export's closing crop already trims an odd side for the encoder.
    private static func storyWidth(forHeight height: CGFloat) -> CGFloat {
        max(1, (height * storyAspect).rounded())
    }
}
