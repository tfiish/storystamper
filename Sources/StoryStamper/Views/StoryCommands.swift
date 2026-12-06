import AppKit
import SwiftUI

/// The menu bar. Every command and every choice the app offers has a menu
/// item, which is what makes them discoverable, keyboard-reachable, and
/// visible to assistive software—none of which a button in a sidebar gives you
/// on its own. What is set by dragging—a slider, a block's position, the
/// sidebar's width—has none, since a menu item cannot hold a continuous value.
/// SwiftUI supplies the standard Edit menu around these.
struct StoryCommands: Commands {
    @Bindable var project: StoryProject

    var body: some Commands {
        // The app menu's About opened the system panel while the sidebar
        // opened ours; now both open the same sheet.
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppInfo.displayName)") { project.isShowingAbout = true }
                .disabled(project.isModalUp)
        }

        // Every command below that changes the project or opens a sheet is
        // disabled while one is up (`isModalUp`). The view commands—Export
        // Size, Area Guides, and Theme—change preferences rather than the
        // project, so they stay live. Frame sits among them but is part of the
        // project, and is undoable, so it stands down with the rest.

        // No Settings item. The app has two preferences, and each sits on the
        // control it changes: the export size on the Export button, and what
        // Return does on the Export Complete sheet.

        // A one-window utility has no New, so Open takes its place.
        //
        // No trailing ellipsis, here or anywhere else. The platform
        // convention would put one on every command that opens a panel, and
        // this app deliberately does not: they are the most-used commands in
        // a utility with barely a dozen, and a screen of trailing dots reads
        // as noise rather than as a promise.
        CommandGroup(replacing: .newItem) {
            Button(project.video == nil ? "Open Video" : "Replace Video") {
                project.chooseVideo()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(project.isModalUp)
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Export Video") { project.beginExport() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!project.canExport)

            // The same choice the arrow on the Export button offers, here so
            // it can be reached from the keyboard and without a video open.
            Picker("Export Size", selection: $project.exportResolution) {
                ForEach(ExportResolutionChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
        }

        CommandMenu("Text") {
            Button("Add Block") { project.addBlock() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!project.canAddBlock || project.isModalUp)

            // Not Command-Delete: that is delete-to-beginning-of-line in any
            // text view, and a menu key equivalent beats the responder chain,
            // so it would eat the shortcut while you were typing a caption.
            Button("Remove Block") { project.requestRemoveSelectedBlock() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!project.canRemoveBlock || project.isModalUp)

            // No shortcut, for the same reason: bare Delete does this on the
            // preview, where it can be had only while the preview has focus.
            Button("Clear Text") { project.clearSelectedText() }
                .disabled(!project.canClearText || project.isModalUp)

            Divider()

            ForEach(Array(project.blocks.enumerated()), id: \.element.id) { index, _ in
                Button("Select Block \(index + 1)") { project.selectBlock(index) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .disabled(project.isModalUp)
            }
        }

        CommandMenu("Video") {
            // No shortcut: the space bar already does this from the transport
            // bar, where it can stand down while the text field has focus. A
            // menu key equivalent could not.
            Button(project.isPlaying ? "Pause" : "Play") { project.togglePlayback() }
                .disabled(project.video == nil || project.isModalUp)

            Divider()

            Button("Clear Video") { project.requestClearVideo() }
                .disabled(project.video == nil || project.isModalUp)
        }

        CommandGroup(after: .sidebar) {
            // Not Command-G, which is Find Next everywhere else on the system.
            Toggle("Area Guides", isOn: $project.showSafeArea)
                .keyboardShortcut("a", modifiers: [.command, .shift])

            // Disabled rather than hidden for a video with nothing to crop:
            // a menu that changes shape with the clip is harder to learn than
            // one item that is sometimes dim.
            Picker("Frame", selection: $project.frameAspect) {
                ForEach(FrameAspectChoice.allCases) { aspect in
                    Text(aspect.displayName).tag(aspect)
                }
            }
            .disabled(!project.canChooseFrame || project.isModalUp)

            Picker("Theme", selection: $project.appearance) {
                ForEach(AppearanceChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
        }

        CommandGroup(replacing: .help) {
            if let url = AppInfo.repositoryURL {
                Button("\(AppInfo.displayName) Help") { NSWorkspace.shared.open(url) }
            }
        }
    }
}
