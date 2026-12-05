import SwiftUI

/// The app's own tooltip.
///
/// `.help()` routes through AppKit's tooltip manager, whose delay is roughly a
/// second and is not settable through any public API. `IconButton`, the one
/// control with no other way to say what it is, draws this instead, so the
/// delay is `Motion.tooltipDelay` rather than whatever AppKit allows.
private struct HoverLabelModifier: ViewModifier {
    let text: String

    @State private var task: Task<Void, Never>?
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in hover(inside) }
            .overlay(alignment: .top) { label }
    }

    @ViewBuilder
    private var label: some View {
        if showing {
            Text(text)
                .font(.appSmall)
                .foregroundStyle(.primary)
                .padding(.horizontal, Spacing.small)
                .padding(.vertical, Spacing.hair)
                .background {
                    RoundedRectangle(cornerRadius: Radius.small)
                        .fill(.regularMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.small)
                                .strokeBorder(Color.primary.opacity(Opacity.border), lineWidth: BorderWidth.hairline)
                        }
                }
                .fixedSize()
                .alignmentGuide(.top) { box in box[.bottom] + Spacing.tight }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(1)
        }
    }

    private func hover(_ inside: Bool) {
        task?.cancel()
        guard inside else {
            withAnimation(.easeOut(duration: Motion.quick)) { showing = false }
            return
        }
        task = Task {
            try? await Task.sleep(for: .seconds(Motion.tooltipDelay))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Motion.quick)) { showing = true }
        }
    }
}

extension View {
    /// Names this control on hover, after `Motion.tooltipDelay`, in a label
    /// above it. The one caller sits low in the preview, so there is no
    /// below-the-control variant to choose; add one when a caller needs it.
    func hoverLabel(_ text: String) -> some View {
        modifier(HoverLabelModifier(text: text))
    }
}
