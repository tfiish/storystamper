import SwiftUI

/// The one place a failure is shown, whichever half of the app produced it.
/// The message is always selectable: an FFmpeg exit status is something people
/// copy into an issue, and having to retype it is the whole complaint.
///
/// The quit confirmation's `NSAlert` is not a second answer to this. It asks a
/// question the app must have answered before `windowShouldClose` returns, and
/// a sheet cannot answer synchronously; DEVELOPING.md sets out the reasoning
/// under *The one `NSAlert`*. Nothing that reports a failure goes anywhere but
/// here.
struct FailureSheet: View {
    let failure: StoryFailure
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: Spacing.large) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: IconSize.status))
                .foregroundStyle(Palette.warning)
                .accessibilityHidden(true)

            SheetTitle(failure.title)

            // Scrolls only once it is taller than the cap: the scroll view
            // takes the message's own height up to there, so a short message
            // sizes the sheet exactly as it did without one.
            ScrollView {
                Text(failure.message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: Metrics.sheetTextWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Metrics.failureMessageMaxHeight)
            .fixedSize(horizontal: false, vertical: true)

            Button("Done") { onDismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .sheetChrome()
        // The sheet replaces whatever was on screen without moving focus, so
        // without this a screen reader is told nothing at all about a failure.
        .announced("\(failure.title). \(failure.message)")
    }
}
