import AppKit
import SwiftUI

/// A visible focus indicator for controls that draw themselves—anything using
/// `.buttonStyle(.plain)` or a custom shape—since those get no system focus
/// ring.
///
/// Drawn as a soft halo *outside* the control's bounds. Selection, where a
/// control has it, is drawn inside and at full strength, so the two never read
/// as the same state.
///
/// It appears only when a key press moved focus there. Clicking a control also
/// focuses it, and ringing it then announced something the person had just
/// done with their own mouse—on a three-segment picker it read like a
/// validation error around a control that was working perfectly. Focus the
/// system hands out by itself is the same: when the window opens, the first
/// focusable control gets focus without anyone asking, and the halo it drew
/// was a blue line beside the style sidebar on every launch. Tabbing in still
/// rings it, which is the only case the halo was ever for.
private struct FocusHaloModifier<Outline: InsettableShape>: ViewModifier {
    let isFocused: Bool
    let outline: Outline

    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .overlay {
                outline
                    .strokeBorder(Color.accentColor.opacity(Opacity.focusHalo), lineWidth: FocusHalo.width)
                    .padding(-FocusHalo.inset)
                    .opacity(isVisible ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onChange(of: isFocused, initial: true) { _, focused in
                isVisible = focused && Self.focusCameFromKeyboard
            }
    }

    /// Whatever AppKit is dispatching as focus moves is what moved it. Tab,
    /// Shift-Tab, and the arrow keys all arrive as a key press; a click, a
    /// drop, and the focus a window hands out as it opens do not.
    @MainActor
    private static var focusCameFromKeyboard: Bool {
        NSApp.currentEvent?.type == .keyDown
    }
}

extension View {
    /// Marks this control as holding keyboard focus, for controls the system
    /// draws no focus ring around.
    func focusHalo(_ isFocused: Bool, shape: some InsettableShape) -> some View {
        modifier(FocusHaloModifier(isFocused: isFocused, outline: shape))
    }
}
