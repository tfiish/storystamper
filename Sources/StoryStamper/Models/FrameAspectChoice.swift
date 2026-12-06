import CoreGraphics

/// Which shape of the source is kept.
enum FrameAspectChoice: String, CaseIterable, Identifiable, Sendable {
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
