import SwiftUI

/// Left sidebar: what is being stamped—the video, and how the app presents
/// itself while you work. Styling lives opposite in `StyleSidebarView`.
struct SourceSidebarView: View {
    @Bindable var project: StoryProject

    var body: some View {
        VStack(spacing: 0) {
            Form {
                videoSection
                frameSection
                previewSection
                themeSection
            }
            .formStyle(.grouped)

            footer
        }
        .frame(width: Metrics.sourceSidebarWidth)
        .sheet(item: $project.infoSheet) { sheet in
            switch sheet {
            case .about: AboutView()
            case .settings: SettingsView(project: project)
            }
        }
    }

    private var footer: some View {
        BarStrip {
            VStack(spacing: Spacing.small) {
                HStack(spacing: Spacing.small) {
                    Button("Settings") { project.infoSheet = .settings }
                        .controlSize(.small)
                    Button("About") { project.infoSheet = .about }
                        .controlSize(.small)
                }
                Text("\(AppInfo.displayName) v\(AppInfo.version)")
                    .font(.appSmall)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var videoSection: some View {
        Section("Video") {
            if let video = project.video {
                // Stacked rather than label-and-value rows, because at this
                // width a two-column row would truncate both halves.
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text(video.filename)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        // No hover label. The full path in one is wider than
                        // the pane it pops up in, so it clipped at both ends
                        // and told you less than the filename already does.
                        // VoiceOver still gets the path, where length costs
                        // nothing—the same split the color swatches take.
                        .accessibilityLabel(video.filename)
                        .accessibilityValue(video.url.path)
                    Text(summary(for: video))
                        .font(.appSmall)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel(spokenSummary(for: video))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Replace Video") {
                    project.chooseVideo()
                }

                // Clearing used to be an X floating over the video, which put a
                // destructive control on top of the thing being judged and
                // made its ring compete with the footage behind it. Here it
                // sits with the other thing you can do to a loaded video, and
                // is named rather than drawn.
                Button("Clear Video", role: .destructive) {
                    project.requestClearVideo()
                }
            } else {
                // No button here: the drop prompt filling the pane alongside
                // this already carries the call to action, and two differently
                // styled Open Video buttons on screen at once read as two
                // different things.
                Text("No video loaded")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Dimensions, length, and frame rate on one line—the three things worth
    /// glancing at, in the order you would ask for them.
    private func summary(for video: VideoInfo) -> String {
        var parts = [video.dimensionsText, video.durationText]
        if let rate = video.frameRateText {
            parts.append("\(rate) fps")
        }
        return parts.joined(separator: " · ")
    }

    /// The same three facts, said rather than shown. The visible line leans on
    /// characters a screen reader has no good reading for—`×` becomes "times",
    /// and the middle dots become nothing at all.
    private func spokenSummary(for video: VideoInfo) -> String {
        var parts = [
            "\(Int(video.displaySize.width)) by \(Int(video.displaySize.height))",
            video.durationText,
        ]
        if let rate = video.frameRateText {
            parts.append("\(rate) frames per second")
        }
        return parts.joined(separator: ", ")
    }

    /// Present only when the Story frame would trim something: a clip that
    /// is already 9:16 has no slice to choose, and a section of controls that
    /// can do nothing is worse than no section. It comes and goes with the
    /// video, never while one is loaded, so nothing shifts under the pointer.
    ///
    /// Position stays put and goes disabled under Original, for the same
    /// reason the block picker does: controls that stay beat controls that
    /// move.
    @ViewBuilder
    private var frameSection: some View {
        if project.canChooseFrame {
            Section("Frame") {
                GlyphPicker(
                    title: "Frame",
                    selection: $project.frameAspect,
                    items: FrameAspect.allCases,
                    name: { $0.displayName }
                ) { aspect in
                    Image(systemName: aspect.symbolName)
                }

                Slider(value: $project.framePosition, in: Framing.positionRange) {
                    Text("Position")
                }
                .disabled(project.frameAspect != .story)
                .accessibilityLabel("Frame position")
                .accessibilityValue(spokenPosition)
                .accessibilityHint("Chooses which part of the video the Story frame keeps.")
            }
        }
    }

    /// Left, center, and right are the three positions with names; anything
    /// between is said as how far across it is.
    private var spokenPosition: String {
        let position = project.framePosition
        if position == Framing.positionRange.lowerBound { return "Left" }
        if position == Framing.positionRange.upperBound { return "Right" }
        if position == Framing.centered { return "Center" }
        return position.formatted(.percent.precision(.fractionLength(0)))
    }

    private var previewSection: some View {
        Section("Preview") {
            Toggle("Area Guides", isOn: $project.showSafeArea)
            Text("Shows approximately where Instagram's UI covers the top and bottom of a Story.")
                .font(.appSmall)
                .foregroundStyle(.secondary)
        }
    }

    /// Its own section, not a row under Preview: this changes the whole app,
    /// including the open, save, and color panels, rather than anything about
    /// the preview.
    private var themeSection: some View {
        Section("Theme") {
            GlyphPicker(
                title: "Theme",
                selection: $project.appearance,
                items: AppearanceChoice.allCases,
                name: { $0.displayName }
            ) { choice in
                Image(systemName: choice.symbolName)
            }
        }
    }
}
