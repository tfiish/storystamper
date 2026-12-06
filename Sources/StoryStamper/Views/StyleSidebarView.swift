import SwiftUI

/// Right sidebar: how the text looks and where it sits, plus the export
/// action. All controls edit the selected block.
struct StyleSidebarView: View {
    @Bindable var project: StoryProject
    @FocusState private var textEditorFocused: Bool

    private var noVideo: Bool { project.video == nil }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                // Nothing in here means anything without a video: a block is
                // placed against the video's frame, and no overlay renders
                // until one is loaded. Better to gray the lot than to let
                // someone style an overlay that does not exist.
                //
                // Disabled per section rather than on the Form, because
                // disabling the Form disables its scroll view too—so at a
                // short window the grayed-out panel could not be scrolled to
                // see the rest of itself, which reads as broken rather than
                // as unavailable.
                textSection.disabled(noVideo)
                styleSection.disabled(noVideo)
                backgroundSection.disabled(noVideo)
            }
            .formStyle(.grouped)
            // A Form scrolls, and by default it rubber-bands even when
            // everything already fits, so the panel moved under a trackpad
            // swipe with nothing to show for it. It scrolls only when there is
            // more than the window holds.
            .scrollBounceBehavior(.basedOnSize)

            exportFooter
        }
        .frame(width: project.styleSidebarWidth)
        // The transport bar gives up the space bar while this is true, so a
        // space typed into the Story text stays a space.
        .onChange(of: textEditorFocused) { _, focused in
            project.isEditingText = focused
        }
        // Double-clicking a block on the preview selects it and lands here,
        // so the caret arrives in the field that holds that block's text.
        .onChange(of: project.textFocusRequests) { _, _ in
            textEditorFocused = true
        }
    }

    private var textSection: some View {
        Section("Story Text") {
            // Always present, even at one block: it used to appear when the
            // second block did, shifting every control below it. Disabled
            // controls that stay put beat controls that move.
            Picker("Block", selection: blockSelection) {
                ForEach(Array(project.blocks.enumerated()), id: \.element.id) { index, _ in
                    Text("Block \(index + 1)").tag(index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!project.hasSeveralBlocks)

            TextEditor(text: $project.selectedBlock.text)
                .font(.appRegular)
                .frame(minHeight: Metrics.textEditorMinHeight)
                .scrollContentBackground(.hidden)
                .focused($textEditorFocused)
                .accessibilityLabel("Story text")

            HStack {
                Button("Add Block") {
                    project.addBlock()
                }
                .disabled(!project.canAddBlock)

                Button("Remove Block", role: .destructive) {
                    project.requestRemoveSelectedBlock()
                }
                .disabled(!project.canRemoveBlock)
            }

            Text("Drag or use arrow keys to reposition.")
                .font(.appSmall)
                .foregroundStyle(.secondary)
        }
    }

    private var styleSection: some View {
        Section("Text Style") {
            LabeledContent("Font") {
                GlyphPicker(
                    title: "Font",
                    selection: $project.selectedBlock.style.font,
                    items: FontChoice.allCases,
                    name: { $0.displayName }
                ) { choice in
                    FontSample.image(for: choice)
                }
            }

            SliderRow(
                title: "Size",
                value: $project.selectedBlock.style.fontSize,
                range: OverlayStyle.fontSizeRange,
                format: { "\(Int($0))" },
                spokenName: "Text size"
            )

            LabeledContent("Alignment") {
                GlyphPicker(
                    title: "Alignment",
                    selection: $project.selectedBlock.style.alignment,
                    items: TextAlignmentChoice.allCases,
                    name: { $0.displayName }
                ) { choice in
                    Image(systemName: choice.symbolName)
                }
            }

            LabeledContent("Color") {
                ColorRow(spokenName: "Text color", presets: ColorPreset.text, selection: styleBinding(\.textColor))
            }
        }
    }

    private var backgroundSection: some View {
        let enabled = project.selectedBlock.style.backgroundEnabled
        return Section {
            // Grouped so unchecking dims only the controls, never the header
            // checkbox that turns them back on. Rows stay visible at a fixed
            // height rather than collapsing.
            Group {
                LabeledContent("Color") {
                    ColorRow(spokenName: "Background color", presets: ColorPreset.background, selection: styleBinding(\.backgroundColor))
                }

                SliderRow(
                    title: "Opacity",
                    value: $project.selectedBlock.style.backgroundOpacity,
                    range: OverlayStyle.backgroundOpacityRange,
                    format: { "\(Int($0 * 100))%" },
                    spokenName: "Background opacity",
                    // The slider stops at 10% so "enabled" always means
                    // visible; removing the box entirely is the checkbox's
                    // job, and nothing else says so.
                    hint: "Ranges from 10% to 100%. Uncheck Text Background to remove the box entirely."
                )

                SliderRow(
                    title: "Padding",
                    value: $project.selectedBlock.style.padding,
                    range: OverlayStyle.paddingRange,
                    format: { "\(Int($0))" },
                    spokenName: "Background padding"
                )
            }
            .disabled(!enabled)
        } header: {
            // Label first, checkbox after it.
            HStack(spacing: Spacing.small) {
                Text("Text Background")
                Toggle("Text Background", isOn: $project.selectedBlock.style.backgroundEnabled)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                Spacer()
            }
        }
    }

    private var exportFooter: some View {
        BarStrip {
            VStack(spacing: Spacing.small) {
                // One control for the export and the size it is made at:
                // the button exports, and the arrow beside it opens the two
                // sizes. The choice persists, so the label always names what
                // the next click will produce.
                Menu {
                    Section("Export Size") {
                        ForEach(ExportResolutionChoice.allCases) { choice in
                            // A toggle rather than a button, for the tick on
                            // the current choice. The second line of text is
                            // the item's subtitle.
                            Toggle(isOn: exportSizeBinding(choice)) {
                                Text(choice.displayName)
                                Text(choice.detail)
                            }
                        }
                    }
                } label: {
                    Text(project.exportResolution.exportTitle)
                        .frame(maxWidth: .infinity)
                } primaryAction: {
                    project.beginExport()
                }
                .menuStyle(.button)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!project.canExport)

                if project.video == nil {
                    // "Open", not "Load": the same verb the File menu and the
                    // open panel use for this action.
                    footerHint("Open a video to enable these controls.")
                } else if !project.hasSomethingToExport {
                    // Not shown while a Story frame is cropping the video:
                    // that is already an export, text or no text.
                    footerHint("Enter text to export.")
                }
            }
        }
    }

    /// Reads the selected block, and writes through `selectBlock` so a pick
    /// here is a selection on the preview too.
    private var blockSelection: Binding<Int> {
        Binding(
            get: { project.selectedIndex },
            set: { project.selectBlock($0) }
        )
    }

    /// On when `choice` is the current size. Turning one on selects it;
    /// turning the current one off does nothing, since there is no third
    /// state to fall back to.
    private func exportSizeBinding(_ choice: ExportResolutionChoice) -> Binding<Bool> {
        Binding(
            get: { project.exportResolution == choice },
            set: { isOn in
                if isOn { project.exportResolution = choice }
            }
        )
    }

    private func footerHint(_ message: String) -> some View {
        Text(message)
            .font(.appSmall)
            .foregroundStyle(.secondary)
    }

    private func styleBinding(_ keyPath: WritableKeyPath<OverlayStyle, RGBAColor>) -> Binding<RGBAColor> {
        Binding(
            get: { project.selectedBlock.style[keyPath: keyPath] },
            set: { project.selectedBlock.style[keyPath: keyPath] = $0 }
        )
    }
}
