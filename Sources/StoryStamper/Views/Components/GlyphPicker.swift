import AppKit
import SwiftUI

/// A row of glyphs where exactly one is chosen: font, alignment, frame, and
/// theme.
///
/// Hand-built rather than a `Picker(.segmented)` for three reasons a segmented
/// picker cannot give us. It reduces a `Text` to a plain segment label and
/// applies its own font, which is why four styled specimens came out
/// identical. It draws no focus ring we can reach. And it cannot caption
/// itself.
///
/// A caption under the row names a choice in words, because a line of symbols
/// never says which one is which. It shows only when it has something to
/// answer: while the pointer rests on the row, where it names the glyph under
/// the pointer; for `Motion.captionLinger` after a change made here; and while
/// the keyboard is on the control. The rest of the time a permanent label
/// under every picker is noise. Its line is reserved either way, so nothing
/// below moves when it appears.
///
/// The focus ring is for the keyboard alone. A click chooses a glyph without
/// taking focus, as a click on a system button does, so the ring never sits
/// around a control the pointer has just finished with.
struct GlyphPicker<Value: Hashable, Glyph: View>: View {
    /// Spoken name of the control itself, e.g. "Font".
    let title: String
    @Binding var selection: Value
    let items: [Value]
    /// Human-readable name of one option, used for the caption and for the
    /// accessibility value.
    let name: (Value) -> String
    @ViewBuilder let glyph: (Value) -> Glyph

    @FocusState private var focused: Bool
    /// Width of the control, measured rather than assumed: the caption cannot
    /// be placed under a segment without knowing how wide a segment is. Nil
    /// until the first layout.
    @State private var controlWidth: CGFloat?
    /// The glyph under the pointer, or nil when the pointer is elsewhere.
    @State private var hovered: Value?
    /// Whether the pointer has rested on the row for `Motion.tooltipDelay`.
    @State private var isHovering = false
    @State private var hoverTask: Task<Void, Never>?
    /// Whether a change made here is still being named.
    @State private var lingering = false
    @State private var lingerTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: Spacing.tight) {
            segments
            caption
        }
    }

    private var isCaptionShown: Bool {
        isHovering || lingering || focused
    }

    /// The choice the caption names: the glyph under the pointer while there
    /// is one, otherwise the current choice.
    private var captioned: Value {
        if isHovering, let hovered { return hovered }
        return selection
    }

    /// One line naming a choice, centered under the glyph it names.
    private var caption: some View {
        Text(name(captioned))
            .font(.appSmall)
            .foregroundStyle(.secondary)
            .fixedSize()
            .offset(x: captionOffset)
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.captionHeight)
            .opacity(isCaptionShown ? 1 : 0)
            .animation(.easeOut(duration: Motion.quick), value: focused)
            .accessibilityHidden(true)
    }

    /// Width of one segment inside the track, and the track's inner width.
    private func segmentGeometry(_ controlWidth: CGFloat) -> (segment: CGFloat, inner: CGFloat) {
        let inner = controlWidth - BorderWidth.emphasis * 2
        let gaps = BorderWidth.hairline * CGFloat(items.count - 1)
        return ((inner - gaps) / CGFloat(items.count), inner)
    }

    /// How far the caption sits from the control's center: on its segment's
    /// center, then pulled back in by however much it would otherwise hang off
    /// the end of the control.
    ///
    /// Both halves of that are needed. A name wider than its own segment has
    /// to overhang, and under the first or last segment that overhang would
    /// leave the control, where the row around it clips—which is what an
    /// unconditional pin to the outer edge used to prevent. The pin paid for
    /// it with every name that fitted: "Dark", under the third of three
    /// segments, sat eleven points to the right of the moon it named. Clamping
    /// only where there is genuinely no room moves nothing that fits, and
    /// moves "Monospace" by about twelve points instead of twenty-four.
    private var captionOffset: CGFloat {
        guard let controlWidth,
              let index = items.firstIndex(of: captioned) else { return 0 }

        let (segment, inner) = segmentGeometry(controlWidth)
        let segmentCenter = CGFloat(index) * (segment + BorderWidth.hairline) + segment / 2

        let room = inner / 2 - CaptionWidth.of(name(captioned)) / 2
        // A name wider than the whole control cannot be kept inside it, and
        // the least bad place for that is the middle.
        guard room > 0 else { return 0 }
        return min(max(segmentCenter - inner / 2, -room), room)
    }

    /// The item under a point in the track's coordinates. Read from the
    /// pointer's position rather than from each segment's own hover, because
    /// the hairline between two segments belongs to neither, and crossing it
    /// would otherwise flick the caption back to the current choice and out
    /// again.
    private func item(at x: CGFloat) -> Value? {
        guard let controlWidth, !items.isEmpty else { return nil }
        let (segment, _) = segmentGeometry(controlWidth)
        let index = Int((x - BorderWidth.emphasis) / (segment + BorderWidth.hairline))
        return items[min(max(index, 0), items.count - 1)]
    }

    private var segments: some View {
        HStack(spacing: BorderWidth.hairline) {
            ForEach(items, id: \.self) { item in
                segment(item)
            }
        }
        .padding(BorderWidth.emphasis)
        .background {
            RoundedRectangle(cornerRadius: Radius.small)
                .fill(.quaternary)
        }
        .background {
            // Measured around the segments rather than the whole picker,
            // because the segments are what the caption lines up with.
            GeometryReader { proxy in
                Color.clear
                    .onChange(of: proxy.size.width, initial: true) { _, width in
                        controlWidth = width
                    }
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location): hover(over: item(at: location.x))
            case .ended: hover(over: nil)
            }
        }
        .focusable(interactions: .activate)
        .focused($focused)
        .focusEffectDisabled()
        .focusHalo(focused, shape: RoundedRectangle(cornerRadius: Radius.small))
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            move(by: press.key == .leftArrow ? -1 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(name(selection))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = move(by: 1)
            case .decrement: _ = move(by: -1)
            @unknown default: break
            }
        }
    }

    private func segment(_ item: Value) -> some View {
        let isSelected = item == selection
        return glyph(item)
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.segmentHeight)
            .background {
                RoundedRectangle(cornerRadius: Radius.small - BorderWidth.emphasis)
                    .fill(Palette.segment)
                    .shadow(color: .black.opacity(Opacity.segmentShadow), radius: BorderWidth.hairline)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { choose(item) }
            .accessibilityHidden(true)
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard let index = items.firstIndex(of: selection) else { return .ignored }
        let next = index + offset
        guard items.indices.contains(next) else { return .handled }
        choose(items[next])
        return .handled
    }

    /// A change made in this control, which the caption names for a moment.
    /// A change from anywhere else—the Theme menu, or selecting another text
    /// block—goes through the binding alone and names nothing, so switching
    /// blocks does not flash a caption under every picker at once.
    private func choose(_ item: Value) {
        selection = item
        lingerTask?.cancel()
        withAnimation(.easeOut(duration: Motion.quick)) { lingering = true }
        lingerTask = Task {
            try? await Task.sleep(for: .seconds(Motion.captionLinger))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Motion.quick)) { lingering = false }
        }
    }

    /// The same rest-then-show timing as `hoverLabel`, so moving the pointer
    /// across the sidebar does not blink a caption under every picker it
    /// passes. Once shown, the caption follows the pointer without a delay.
    private func hover(over item: Value?) {
        hovered = item
        guard item != nil else {
            hoverTask?.cancel()
            hoverTask = nil
            withAnimation(.easeOut(duration: Motion.quick)) { isHovering = false }
            return
        }
        guard !isHovering, hoverTask == nil else { return }
        hoverTask = Task {
            try? await Task.sleep(for: .seconds(Motion.tooltipDelay))
            guard !Task.isCancelled else { return }
            hoverTask = nil
            withAnimation(.easeOut(duration: Motion.quick)) { isHovering = true }
        }
    }
}

/// Caption widths, measured once each and kept.
///
/// `Font.appSmall` is the system font at `TextSize.small`, so AppKit measures
/// exactly what SwiftUI will draw—which is what lets the caption be placed
/// without a second layout pass to discover how wide it came out.
@MainActor
private enum CaptionWidth {
    private static var cache: [String: CGFloat] = [:]

    static func of(_ text: String) -> CGFloat {
        if let cached = cache[text] { return cached }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: TextSize.small)]
        let width = NSAttributedString(string: text, attributes: attributes).size().width
        cache[text] = width
        return width
    }
}
