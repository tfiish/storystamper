import SwiftUI

// The single source of truth for every number the interface draws with.
// If a view needs a value that is not here, add it here first rather than
// inlining a literal—that is how drift starts. That rule covers color alpha,
// motion, and stroke patterns as much as it covers geometry.

// MARK: - Type

/// The only text sizes allowed in the app. Every entry has a `Font` below it;
/// a size with no font is a size nothing can reach, so the two lists stay
/// exactly in step.
enum TextSize {
    static let small: CGFloat = 10
    static let regular: CGFloat = 13
    static let title: CGFloat = 16
    static let display: CGFloat = 28
}

extension Font {
    /// Secondary chrome: hints, captions, and the version label.
    static let appSmall = Font.system(size: TextSize.small)
    /// Numbers that update in place, so digits keep a constant width.
    static let appSmallDigits = Font.system(size: TextSize.small).monospacedDigit()
    /// Body copy and text input.
    static let appRegular = Font.system(size: TextSize.regular)
    /// A section heading set outside a Form, matching the headers a grouped
    /// Form draws for its own sections.
    static let appHeading = Font.system(size: TextSize.regular, weight: .bold)
    /// Prominent headings, and the only font a sheet title takes.
    static let appTitle = Font.system(size: TextSize.title, weight: .semibold)
    /// Supporting copy under a display line: heading size without the weight,
    /// so it reads as a caption to the line above rather than a second heading.
    static let appSubtitle = Font.system(size: TextSize.title)
    /// The empty window's one line of instruction. Nothing else is on screen
    /// to compete with it, so it is the only text larger than a heading.
    static let appDisplay = Font.system(size: TextSize.display, weight: .semibold)
}

// MARK: - Spacing

/// A 4-point grid. All gaps and insets come from here.
enum Spacing {
    static let hair: CGFloat = 2
    static let tight: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
}

// MARK: - Shape

enum Radius {
    static let small: CGFloat = 6
    static let medium: CGFloat = 12
}

enum BorderWidth {
    static let hairline: CGFloat = 1
    static let emphasis: CGFloat = 2
    static let strong: CGFloat = 3
}

enum Stroke {
    /// Dash pattern for the selected-block ring.
    static let selectionDash: [CGFloat] = [5, 4]
}

/// The keyboard-focus indicator for controls that draw themselves and so get
/// no system focus ring.
enum FocusHalo {
    static let width: CGFloat = BorderWidth.strong
    /// An optical offset rather than layout: the halo sits outside the
    /// control's own border, so it is not held to the spacing grid.
    static let inset: CGFloat = 5
}

// MARK: - Color alpha

/// Named alpha values. The app draws over video, where a handful of washes and
/// hairlines do all the work; naming them stops four near-identical numbers
/// from accumulating for the same visual job.
///
/// These are independent by design. Where two happen to hold the same number
/// today that is a coincidence, not a duplication—do not collapse them.
enum Opacity {
    /// A drop shadow over video, such as the one under a snapped midline.
    static let scrim: Double = 0.5
    /// Large dimmed region that must stay see-through, such as a safe-area zone.
    static let wash: Double = 0.25
    /// Video the chosen frame leaves out. Heavier than `wash`, because this
    /// has to read as gone rather than as merely covered.
    static let discard: Double = 0.65
    /// Thin light rule drawn over video.
    static let rule: Double = 0.5
    /// Border on a control sitting against the window background.
    static let border: Double = 0.3
    /// Selection ring: around the active block, and around the chosen swatch.
    static let ring: Double = 0.8
    /// Halo marking keyboard focus. Deliberately softer than `ring`, so focus
    /// and selection never read as the same thing on the same control.
    static let focusHalo: Double = 0.35
    /// Lift under the selected segment of a glyph picker.
    static let segmentShadow: Double = 0.12
}

// MARK: - Color

/// The only colors this app names for itself.
///
/// Everything else comes from the system's semantic styles—`.primary`,
/// `.secondary`, `.tertiary`, `.tint`, `Color.accentColor`—which already track
/// appearance, contrast settings, and the user's accent choice. Reach for one
/// of those first; a named color here is for the cases where no system
/// semantic carries the meaning.
///
/// The emphasis ramp is a convention rather than a token, because SwiftUI's
/// hierarchical styles cannot be stored and passed around without losing what
/// makes them useful. It is: `.primary` for content, `.secondary` for hints,
/// captions, and readouts, and `.tertiary` for text that should be findable
/// but never read—which in practice is the version label alone.
enum Palette {
    /// A finished export. No system semantic means "this worked".
    static let success = Color.green
    /// A failure, anywhere it is shown.
    static let warning = Color.orange
    /// Around the video in the preview, and behind the empty window's prompt.
    ///
    /// Dark mode keeps AppKit's under-page color. Light mode does not: there
    /// it is a mid gray, about #A1A1A1, which made the empty window open on a
    /// heavy slab between two near-white sidebars. A quiet light gray, a step
    /// darker than the sidebar cards, keeps three distinct areas without it,
    /// and footage still stands well clear of it once a video is open.
    static let backdrop = Color(nsColor: NSColor(name: "StoryStamperBackdrop") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .underPageBackgroundColor
            : lightBackdrop
    })
    private static let lightBackdrop = NSColor(srgbRed: 0xE3 / 255.0, green: 0xE3 / 255.0, blue: 0xE6 / 255.0, alpha: 1)
    /// The selected segment's fill, as AppKit's own segmented control draws it.
    static let segment = Color(nsColor: .controlColor)
}

// MARK: - Motion

enum Motion {
    /// Guides appearing and disappearing: fast enough to feel instant.
    static let quick: Double = 0.1
    /// How long a burst of edits is gathered before the overlay is redrawn.
    /// Short enough to feel live while typing; long enough that dragging a
    /// slider at 60 Hz does not queue a full-resolution raster per frame.
    static let renderCoalesce: Double = 0.05
    /// How long the pointer must rest on a control before its name appears.
    /// Well under the system tooltip delay, which is not publicly settable—
    /// which is the whole reason these controls draw their own.
    static let tooltipDelay: Double = 0.25
    /// How long a glyph picker keeps naming a choice after you make one, once
    /// the pointer has gone: long enough to read one word, short enough that
    /// the name is gone before you have looked away and back.
    static let captionLinger: Double = 1.5
    /// Interpolation between FFmpeg's twice-a-second progress reports.
    static let progress: Double = 0.6
    /// How long a burst of edits of one kind stays a single undo step. Long
    /// enough that one slider drag is one Command-Z; short enough that two
    /// deliberate adjustments are two.
    static let undoCoalesce: Double = 0.75
    /// How often the export sheet's remaining-time estimate is recomputed
    /// between FFmpeg's progress reports.
    static let clock: Double = 1
}

// MARK: - Instagram

/// Numbers that describe Instagram rather than this app: where its interface
/// covers a Story. They live here for the same reason everything else does—so
/// no view carries a raw value—and they are the only entries here that would
/// change because somebody else redesigned something.
///
/// A `textPadding` used to sit alongside these, offered in the sidebar as
/// Instagram's own text padding. Nothing measured it; 20 is a good starting
/// number, which is all it ever was, so it is now the padding a new install
/// opens on and claims nothing about anyone else's app.
enum Instagram {
    /// Fraction of the frame's height that Instagram's own UI covers. Drawn
    /// as guides only, never part of an export.
    static let topSafeFraction: CGFloat = 0.13
    static let bottomSafeFraction: CGFloat = 0.16
}

// MARK: - Icons

/// SF Symbol sizes. Kept separate from `TextSize` because glyphs are balanced
/// optically against their surroundings rather than set on the type scale.
enum IconSize {
    /// A mark drawn inside another control, such as the tick on a swatch.
    static let badge: CGFloat = 9
    /// A letterform specimen inside a segmented control.
    static let sample: CGFloat = 14
    static let medium: CGFloat = 16
    static let large: CGFloat = 26
    static let status: CGFloat = 34
    static let emptyState: CGFloat = 44
}

// MARK: - Interaction

/// Gesture tolerances and step sizes. These are hit distances and increments
/// rather than layout, so they are deliberately not held to the 4-point grid.
enum Interaction {
    /// How close, in preview points, a drag must come to a midline before it
    /// snaps. Measured on screen so the feel is the same at any window size.
    static let snapTolerance: CGFloat = 9
    /// Arrow-key step, in normalized frame coordinates—roughly 4 px on a
    /// 1080×1920 frame.
    static let nudgeFine: CGFloat = 0.002
    /// Shift-arrow step, for crossing the frame quickly.
    static let nudgeCoarse: CGFloat = 0.02
    /// The shortest range the scrubber is given, in seconds, so a clip that
    /// reports no duration still yields a slider with somewhere to go.
    static let scrubFloor: Double = 0.01
}

// MARK: - Component sizes

/// Component sizes.
///
/// As with `Opacity`, entries here are independent: where two hold the same
/// number today that is a coincidence rather than a duplication. A paragraph
/// measure and a progress bar are not the same thing because they happen to
/// be equally wide.
enum Metrics {
    /// The source sidebar is fixed and deliberately narrow: it holds two
    /// lines of metadata and a handful of short controls, and every point it
    /// gives up goes to the preview, which is the thing being judged.
    static let sourceSidebarWidth: CGFloat = 200
    /// The style sidebar is user-resizable within these bounds. Below the
    /// lower bound the slider-plus-readout rows start wrapping; above the
    /// upper bound it is just taking space from the video.
    static let styleSidebarWidth: CGFloat = 300
    static let minStyleSidebarWidth: CGFloat = 260
    static let maxStyleSidebarWidth: CGFloat = 380
    static let styleSidebarRange: ClosedRange<CGFloat> = minStyleSidebarWidth...maxStyleSidebarWidth

    static let minPreviewWidth: CGFloat = 360
    /// Derived, so changing a sidebar or the preview minimum can never leave
    /// the window able to squeeze the preview below its own minimum.
    static let minWindowWidth: CGFloat = sourceSidebarWidth + minStyleSidebarWidth + minPreviewWidth + BorderWidth.hairline * 2
    /// The style sidebar is the taller pane, and this is the height it needs
    /// to show all three sections without scrolling. Only the text editor's
    /// minimum is a number we pick; the rest is the measured height of the
    /// fixed rows and the pinned footer around it. Naming the two separately
    /// means raising the editor's minimum raises the window's too, rather
    /// than silently introducing the scroll 1.3.0 set out to remove.
    static let styleSidebarChromeHeight: CGFloat = 570
    static let minWindowHeight: CGFloat = textEditorMinHeight + styleSidebarChromeHeight
    static let defaultWindowWidth: CGFloat = 1240
    static let defaultWindowHeight: CGFloat = 820

    /// Right-aligned numeric readout beside a slider.
    static let readoutWidth: CGFloat = 32
    /// Color preset swatch diameter.
    static let swatch: CGFloat = 16
    /// The tap target for any icon-only button. Named for the round button
    /// that used to float over the video; the name outlived it, and renaming
    /// a token to match one caller's history is not worth a diff.
    static let overlayButton: CGFloat = 24
    /// One segment of a glyph picker, matching a small segmented control.
    static let segmentHeight: CGFloat = 22
    /// Grab area straddling the sidebar splitter. Wider than the hairline it
    /// sits on, so the drag is reachable without pixel-hunting.
    static let splitterHitWidth: CGFloat = 8
    /// The line under a glyph picker naming the current choice. Fixed, so the
    /// row does not change height as the name changes.
    static let captionHeight: CGFloat = 14
    static let textEditorMinHeight: CGFloat = 100

    static let sheetMinWidth: CGFloat = 340
    static let sheetWidth: CGFloat = 420
    /// Paragraph measure for wrapped body copy inside a sheet.
    static let sheetTextWidth: CGFloat = 280
    /// The tallest a failure message grows before it scrolls, so a long
    /// FFmpeg tail cannot push the Done button off the screen.
    static let failureMessageMaxHeight: CGFloat = 240
    /// The export sheet's progress bar.
    static let progressWidth: CGFloat = 280
}
