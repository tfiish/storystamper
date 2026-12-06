import SwiftUI
import UniformTypeIdentifiers

/// The center pane: drop zone, video preview with draggable overlays,
/// safe-area guides, and transport controls.
struct VideoPreviewView: View {
    @Bindable var project: StoryProject
    @State private var isDropTargeted = false
    @State private var dragStartCenter: CGPoint?
    @State private var snappedToCenterX = false
    @State private var snappedToCenterY = false
    /// Whether the preview holds keyboard focus, which is what makes the
    /// arrow keys nudge the selected block.
    @FocusState private var previewFocused: Bool
    /// Whether a block is selected *on the preview*, as opposed to merely
    /// being the one the sidebar edits. Clicking the video away from every
    /// block drops it, which takes the ring away and leaves the arrow keys
    /// and Delete with nothing to act on. The sidebar always has a target,
    /// so this is the preview's own idea of selection and lives here.
    @State private var blockSelected = true

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Palette.backdrop
                if project.video != nil {
                    previewCanvas
                } else {
                    dropPrompt
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: Radius.medium)
                        .strokeBorder(Color.accentColor, lineWidth: BorderWidth.strong)
                        .padding(Spacing.small)
                }
            }
            .focusable(project.video != nil)
            .focused($previewFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                nudge(press)
            }
            // Bare Delete, which no menu item can carry: a key equivalent
            // beats the responder chain, so it would delete a block instead
            // of a character while the Story text had focus. Here it is
            // reached only while the preview itself holds focus.
            .onKeyPress(keys: [Self.deleteKey, .deleteForward], phases: [.down]) { _ in
                deleteSelection()
            }
            // Anything that moves the sidebar's target—Command-1, Add Block,
            // Remove Block—is also a selection, so the ring comes back for it
            // without each of those paths having to say so.
            .onChange(of: project.selectedIndex) { blockSelected = true }
            .onChange(of: project.blocks.count) { blockSelected = true }
            // Naming the block that is already the target moves nothing, so
            // it arrives as a count: with one block, Select Block 1 is the
            // only way back from a click on the video short of clicking the
            // block itself.
            .onChange(of: project.selectionRequests) { blockSelected = true }
            .accessibilityLabel("Video preview")
            .accessibilityHint("Arrow keys move the selected block. Hold Shift to move farther. Delete removes it, or clears its text if it is the only block.")

            if project.video != nil {
                TransportBar(project: project)
            }
        }
    }

    // MARK: - Keyboard placement

    /// Arrow keys are the non-mouse route to positioning, and the precise one:
    /// a fine step is about four pixels on a 1080-wide frame.
    private func nudge(_ press: KeyPress) -> KeyPress.Result {
        guard project.video != nil, blockSelected else { return .ignored }
        let step = press.modifiers.contains(.shift) ? Interaction.nudgeCoarse : Interaction.nudgeFine
        switch press.key {
        case .upArrow: project.nudgeSelectedBlock(dx: 0, dy: -step)
        case .downArrow: project.nudgeSelectedBlock(dx: 0, dy: step)
        case .leftArrow: project.nudgeSelectedBlock(dx: -step, dy: 0)
        case .rightArrow: project.nudgeSelectedBlock(dx: step, dy: 0)
        default: return .ignored
        }
        return .handled
    }

    /// The Delete key as a key *press* reports itself: DEL. Not
    /// `KeyEquivalent.delete`, which is backspace—the character a menu
    /// shortcut carries, and the one `keyboardShortcut` still wants. The two
    /// never meet, so matching the constant here left the key doing nothing.
    private static let deleteKey = KeyEquivalent("\u{7F}")

    /// Delete removes the selected block, or empties the last one. Ignored
    /// rather than swallowed when there is nothing to delete, so the key is
    /// still the system's to beep about.
    private func deleteSelection() -> KeyPress.Result {
        guard project.video != nil, blockSelected else { return .ignored }
        return project.deleteSelectedBlock() ? .handled : .ignored
    }

    // MARK: - Empty state

    private var dropPrompt: some View {
        VStack(spacing: Spacing.large) {
            Image(systemName: "film.stack")
                .font(.system(size: IconSize.emptyState, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Drag a video here")
                .font(.appDisplay)
            Text("MP4, MOV, or M4V")
                .font(.appSubtitle)
                .foregroundStyle(.secondary)
            Button("Browse") {
                project.chooseVideo()
            }
            // Browse leans on "Drag a video here" above it to say what is
            // being browsed for. A screen reader can reach the button on its
            // own, so it hears the action's real name.
            .accessibilityLabel("Open Video")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: - Preview

    private var previewCanvas: some View {
        GeometryReader { geometry in
            if let video = project.video, let frameSize = project.frameSize {
                let videoRect = fittedRect(for: video.displaySize, in: geometry.size)
                // The part of the video that is kept. Everything drawn over
                // the video—guides, blocks, midlines—is placed in this rect
                // rather than the video's, because this is the frame that is
                // exported. With the original frame chosen the two are equal.
                let frameRect = subrect(project.framing.unitRect(in: video.displaySize), of: videoRect)
                ZStack(alignment: .topLeading) {
                    PlayerLayerView(player: project.player)
                        .frame(width: videoRect.width, height: videoRect.height)
                        .offset(x: videoRect.minX, y: videoRect.minY)

                    // Not behind the Area Guides toggle: the guides are a
                    // hint about Instagram, and this is what the export cuts.
                    if frameRect != videoRect {
                        CropShade(videoRect: videoRect, frameRect: frameRect)
                    }

                    if project.showSafeArea {
                        SafeAreaGuides(frameRect: frameRect)
                    }

                    ForEach(Array(project.blocks.enumerated()), id: \.element.id) { index, block in
                        if let overlay = project.overlay(for: block) {
                            overlayView(overlay, blockIndex: index, frameSize: frameSize, frameRect: frameRect)
                        }
                    }

                    CenterGuides(
                        frameRect: frameRect,
                        showVertical: snappedToCenterX,
                        showHorizontal: snappedToCenterY
                    )

                    // The preview takes keyboard focus but is drawn by hand,
                    // so it gets no system ring. The block's dashed ring only
                    // stands in once a block has rendered; with the text
                    // still empty, Tab landed here and nothing changed. The
                    // halo goes around the kept frame, the thing the arrow
                    // keys act within, rather than the whole pane.
                    Color.clear
                        .frame(width: frameRect.width, height: frameRect.height)
                        .focusHalo(previewFocused, shape: Rectangle())
                        .offset(x: frameRect.minX, y: frameRect.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        // The content inset. The drop-target ring is deliberately tighter
        // (`Spacing.small`), because it marks the pane that accepts the file
        // rather than the canvas inside it—so it reads as sitting outside the
        // content, not as a second frame around it.
        .padding(Spacing.medium)
        // Clicking the video away from every block deselects. The shape is
        // taken after the inset so the margin counts as away too, and the
        // blocks are drawn over it, so their own taps land first and never
        // reach this. Only present with a video, which keeps it clear of the
        // drop prompt's button.
        .contentShape(Rectangle())
        .onTapGesture {
            blockSelected = false
        }
    }

    /// The kept frame in preview points: a unit rect from `Framing`, laid
    /// over wherever the video happens to be drawn.
    private func subrect(_ unit: CGRect, of rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX + unit.minX * rect.width,
            y: rect.minY + unit.minY * rect.height,
            width: unit.width * rect.width,
            height: unit.height * rect.height
        )
    }

    /// Aspect-fit rect for the video inside the available space; the kept
    /// frame is cut from it, and every overlay coordinate conversion goes
    /// through that.
    private func fittedRect(for videoSize: CGSize, in container: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0,
              container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / videoSize.width, container.height / videoSize.height)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private func overlayView(_ overlay: RenderedOverlay, blockIndex: Int, frameSize: CGSize, frameRect: CGRect) -> some View {
        let scale = frameRect.width / frameSize.width
        let displaySize = CGSize(width: overlay.pixelSize.width * scale, height: overlay.pixelSize.height * scale)
        let center = OverlayRenderer.clampedCenter(
            project.blocks[blockIndex].center,
            blockSize: overlay.pixelSize,
            frameSize: frameSize
        )
        // The ring marks what the controls—and the arrow keys—are about to
        // act on, so it matters once there is a second block, and whenever the
        // preview has keyboard focus. Not while the preview is deselected,
        // which is the one state where the answer is nothing.
        let isTarget = blockIndex == project.safeSelectedIndex
        let isSelected = isTarget && blockSelected && (project.hasSeveralBlocks || previewFocused)

        return Image(decorative: overlay.cgImage, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: displaySize.width, height: displaySize.height)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Radius.small)
                        .strokeBorder(
                            Color.accentColor.opacity(Opacity.ring),
                            style: StrokeStyle(lineWidth: BorderWidth.emphasis, dash: Stroke.selectionDash)
                        )
                        .padding(-Spacing.tight)
                }
            }
            .position(
                x: frameRect.minX + center.x * frameRect.width,
                y: frameRect.minY + center.y * frameRect.height
            )
            // Declared before the single tap, which is what lets a double
            // click reach this rather than being consumed as two selections.
            .onTapGesture(count: 2) {
                project.beginEditingText(blockIndex: blockIndex)
            }
            .onTapGesture {
                select(blockIndex)
            }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        if dragStartCenter == nil {
                            dragStartCenter = project.blocks[blockIndex].center
                            select(blockIndex)
                        }
                        guard let start = dragStartCenter, frameRect.width > 0, frameRect.height > 0 else { return }

                        var proposed = CGPoint(
                            x: start.x + value.translation.width / frameRect.width,
                            y: start.y + value.translation.height / frameRect.height
                        )

                        // Snap each axis independently to the midline, using a
                        // threshold expressed in screen points.
                        let snapX = abs(proposed.x - Framing.centered) * frameRect.width < Interaction.snapTolerance
                        let snapY = abs(proposed.y - Framing.centered) * frameRect.height < Interaction.snapTolerance
                        if snapX { proposed.x = Framing.centered }
                        if snapY { proposed.y = Framing.centered }
                        if snapX != snappedToCenterX { snappedToCenterX = snapX }
                        if snapY != snappedToCenterY { snappedToCenterY = snapY }

                        project.blocks[blockIndex].center = OverlayRenderer.clampedCenter(
                            proposed,
                            blockSize: overlay.pixelSize,
                            frameSize: frameSize
                        )
                    }
                    .onEnded { _ in
                        dragStartCenter = nil
                        snappedToCenterX = false
                        snappedToCenterY = false
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Block \(blockIndex + 1)")
            .accessibilityValue(project.blocks[blockIndex].text)
            .accessibilityAddTraits(isTarget ? [.isSelected] : [])
            // The double click, in the form a keyboard reaches it by.
            .accessibilityAction(named: "Edit Text") {
                project.beginEditingText(blockIndex: blockIndex)
            }
    }

    /// Selecting a block also takes keyboard focus, so the arrow keys act on
    /// whatever was just clicked without a separate focusing step. Set here
    /// rather than left to `selectedIndex` changing, because clicking the
    /// block that is already the target has to bring the ring back too.
    private func select(_ blockIndex: Int) {
        project.selectedIndex = blockIndex
        blockSelected = true
        previewFocused = true
    }

    // MARK: - Drop handling

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, error in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let dropped = item as? URL {
                url = dropped
            }
            guard let url else {
                // The one way a drop could fail without a word: it goes to
                // the failure sheet like every other load that does not work.
                let detail = error?.localizedDescription ?? "The dropped item is not a file."
                Task { @MainActor in
                    project.failure = StoryFailure(loading: .unreadable(detail))
                }
                return
            }
            Task { @MainActor in
                // loadVideo owns the file-type rule, so the drop path and the
                // open panel cannot disagree about what is acceptable.
                project.loadVideo(from: url)
            }
        }
        return true
    }
}

// MARK: - Alignment guides

/// Midlines that appear only while a drag is snapped to them.
private struct CenterGuides: View {
    let frameRect: CGRect
    let showVertical: Bool
    let showHorizontal: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if showVertical {
                line(width: BorderWidth.hairline, height: frameRect.height)
                    .offset(x: frameRect.midX, y: frameRect.minY)
            }
            if showHorizontal {
                line(width: frameRect.width, height: BorderWidth.hairline)
                    .offset(x: frameRect.minX, y: frameRect.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeOut(duration: Motion.quick), value: showVertical)
        .animation(.easeOut(duration: Motion.quick), value: showHorizontal)
    }

    private func line(width: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.accentColor)
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(Opacity.scrim), radius: BorderWidth.hairline)
    }
}

/// What the chosen frame leaves out, dimmed in place rather than hidden. The
/// whole source stays on screen so the slice can be judged against what it is
/// giving up, which is the entire job of picking one.
private struct CropShade: View {
    let videoRect: CGRect
    let frameRect: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            shade(width: frameRect.minX - videoRect.minX)
                .offset(x: videoRect.minX, y: videoRect.minY)
            shade(width: videoRect.maxX - frameRect.maxX)
                .offset(x: frameRect.maxX, y: videoRect.minY)
            Rectangle()
                .strokeBorder(Color.white.opacity(Opacity.rule), lineWidth: BorderWidth.hairline)
                .frame(width: frameRect.width, height: frameRect.height)
                .offset(x: frameRect.minX, y: frameRect.minY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shade(width: CGFloat) -> some View {
        Rectangle()
            .fill(Color.black.opacity(Opacity.discard))
            .frame(width: max(width, .zero), height: videoRect.height)
    }
}

/// Approximate zones where Instagram's own UI covers a Story. Visual guide
/// only—never part of the export.
private struct SafeAreaGuides: View {
    let frameRect: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            zone(height: frameRect.height * Instagram.topSafeFraction, edge: .top)
                .offset(x: frameRect.minX, y: frameRect.minY)
            zone(height: frameRect.height * Instagram.bottomSafeFraction, edge: .bottom)
                .offset(x: frameRect.minX, y: frameRect.maxY - frameRect.height * Instagram.bottomSafeFraction)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func zone(height: CGFloat, edge: VerticalEdge) -> some View {
        Rectangle()
            .fill(Color.black.opacity(Opacity.wash))
            .overlay(alignment: edge == .top ? .bottom : .top) {
                Rectangle()
                    .fill(Color.white.opacity(Opacity.rule))
                    .frame(height: BorderWidth.hairline)
            }
            .frame(width: frameRect.width, height: height)
    }
}

// MARK: - Transport controls

private struct TransportBar: View {
    @Bindable var project: StoryProject
    @State private var wasPlayingBeforeScrub = false

    var body: some View {
        BarStrip(horizontalPadding: Spacing.large) {
            HStack(spacing: Spacing.medium) {
                IconButton(
                    systemName: project.isPlaying ? "pause.fill" : "play.fill",
                    label: project.isPlaying ? "Pause" : "Play",
                    // AppKit offers key equivalents to the view tree before
                    // the first responder sees the key, so an unconditional
                    // space shortcut would swallow spaces typed into the
                    // Story text.
                    shortcut: project.isEditingText ? nil : KeyboardShortcut(.space, modifiers: [])
                ) {
                    project.togglePlayback()
                }

                Text(VideoInfo.timecode(project.currentTime))
                    .font(.appSmallDigits)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Slider(
                    value: Binding(
                        get: { min(project.currentTime, duration) },
                        set: { project.seek(to: $0) }
                    ),
                    in: 0...duration
                ) { editing in
                    if editing {
                        wasPlayingBeforeScrub = project.isPlaying
                        project.pause()
                    } else if wasPlayingBeforeScrub {
                        project.togglePlayback()
                    }
                }
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(VideoInfo.timecode(project.currentTime)) of \(VideoInfo.timecode(duration))")

                Text(VideoInfo.timecode(duration))
                    .font(.appSmallDigits)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private var duration: Double {
        max(project.video?.duration ?? 0, Interaction.scrubFloor)
    }
}
