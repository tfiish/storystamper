import Combine
import SwiftUI

/// Sheet shown while an export runs, and after it finishes. A failed export
/// leaves this view entirely and comes back as a `FailureSheet`, so there is
/// one place errors are presented rather than one per subsystem.
struct ExportStatusView: View {
    @Bindable var project: StoryProject

    var body: some View {
        VStack(spacing: Spacing.large) {
            switch project.exportPhase {
            case .idle:
                EmptyView()

            case .exporting(let progress):
                // Split out so its once-a-second clock exists only while an
                // export is running, rather than ticking through the finished
                // and failed states where nothing reads it.
                ExportProgressView(project: project, progress: progress)

            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: IconSize.status))
                    .foregroundStyle(Palette.success)
                    .accessibilityHidden(true)
                SheetTitle("Export Complete")
                    .announced("Export complete.")
                // A link on its own line, not a third button in the row
                // below: it is the one action here that leaves the sheet
                // open, and it should not look like a way out of it. That
                // also leaves the row holding exactly the two buttons the
                // Return choice beneath it is about.
                Button("Show in Finder") {
                    project.showExportInFinder()
                }
                .buttonStyle(.link)

                HStack(spacing: Spacing.medium) {
                    ForEach(closingActions) { action in
                        Button(action.displayName) {
                            close(with: action)
                        }
                        .keyboardShortcut(action == project.exportCompletionAction ? .defaultAction : nil)
                    }
                }

                // Which of the two Return presses, chosen on the sheet it
                // applies to. The names and the order are the buttons' own,
                // so the choice and the row above it cannot disagree.
                HStack(spacing: Spacing.small) {
                    Text("Return (Enter):")
                    Picker("Return (Enter)", selection: $project.exportCompletionAction) {
                        ForEach(closingActions) { action in
                            Text(action.displayName).tag(action)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .horizontalRadioGroupLayout()
                    .labelsHidden()
                }
                .font(.appSmall)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                // One line, always: a label stranded above its own radio
                // pair reads as two settings. At small size the row is well
                // under the narrowest sheet, so holding it costs nothing.
                .fixedSize()
            }
        }
        .sheetChrome()
    }

    /// Clear Video, then Done, always in that order. The two used to trade
    /// places so the default sat at the trailing end, which was fine while
    /// the choice lived on another sheet. It is made right under these
    /// buttons now, and a button that jumps when you click a radio beside it
    /// is worse than a blue one in the middle.
    private var closingActions: [ExportCompletionChoice] {
        [.clearVideo, .done]
    }

    private func close(with action: ExportCompletionChoice) {
        switch action {
        case .done: project.finishExport()
        case .clearVideo: project.finishExportAndClearVideo()
        }
    }
}

/// The running half of the export sheet. Owns the clock, so the clock lives
/// exactly as long as the progress readout that depends on it.
private struct ExportProgressView: View {
    @Bindable var project: StoryProject
    let progress: Double

    /// Ticks once a second purely so the remaining-time estimate stays fresh
    /// between FFmpeg's progress updates.
    @State private var now = Date()
    private let clock = Timer.publish(every: Motion.clock, on: .main, in: .common).autoconnect()

    var body: some View {
        // A VStack rather than a Group, because modifiers on a Group are
        // applied to each child—`onReceive` there would open four
        // subscriptions to the same clock instead of one.
        VStack(spacing: Spacing.large) {
            SheetTitle("Exporting Video")

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .frame(width: Metrics.progressWidth)
                // FFmpeg reports about twice a second; interpolating between
                // updates keeps the bar from stepping.
                .animation(.linear(duration: Motion.progress), value: progress)
                .accessibilityLabel("Export progress")
                // The same string the readout below shows, so what is spoken
                // and what is drawn cannot drift—the rule SliderRow follows.
                .accessibilityValue(statusLine)

            Text(statusLine)
                .font(.appSmallDigits)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Button("Cancel") {
                project.cancelExport()
            }
            .keyboardShortcut(.cancelAction)
        }
        .onReceive(clock) { now = $0 }
    }

    /// Percentage plus a remaining-time estimate once there is enough data to
    /// make one honest. The tail of an export is the container rewrite for
    /// faststart, which reports no progress, so it gets its own label.
    private var statusLine: String {
        let percent = Int(progress * 100)
        guard progress < 0.995 else { return "Finishing up…" }
        guard let started = project.exportStartedAt, progress > 0.03 else {
            return "\(percent)%"
        }
        let elapsed = now.timeIntervalSince(started)
        guard elapsed > 1 else { return "\(percent)%" }
        let remaining = elapsed / progress - elapsed
        guard remaining.isFinite, remaining > 0 else { return "\(percent)%" }
        return "\(percent)%, \(formatted(remaining)) remaining"
    }

    /// "about" hedges a quantity, so it only goes in front of one—"about a few
    /// seconds" hedges a hedge.
    private func formatted(_ seconds: Double) -> String {
        if seconds < 10 { return "a few seconds" }
        // Buckets stop at 55 so the step above them is always "a minute"
        // rather than "60 seconds", and the label never leaps a granularity:
        // the old boundary turned an extra tenth of a second at 89.9s into
        // "90 seconds" and then "2 minutes".
        if seconds < 60 { return "about \(min(Int((seconds / 5).rounded()) * 5, 55)) seconds" }
        if seconds < 90 { return "about a minute" }
        return "about \(Int((seconds / 60).rounded())) minutes"
    }
}
