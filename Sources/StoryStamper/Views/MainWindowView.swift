import SwiftUI

struct MainWindowView: View {
    @Bindable private var project = StoryProject.shared
    /// The window's undo manager. Only a view can see it, so this is where it
    /// is handed to the project, which is where the edits happen.
    @Environment(\.undoManager) private var undoManager

    /// One sheet slot for the export, failures, and About alike. Two
    /// `.sheet` modifiers on one window contend for the same presentation—
    /// About used to have its own, in the sidebar, and could be opened over a
    /// running export—and beyond that, an export that fails should turn into
    /// the reason in place, rather than dismissing one sheet and racing
    /// another onto the screen.
    private var modalVisible: Binding<Bool> {
        Binding(
            get: { project.isModalUp },
            set: { visible in
                if !visible {
                    project.failure = nil
                    project.finishExport()
                    project.isShowingAbout = false
                }
            }
        )
    }

    var body: some View {
        panes
            .sheet(isPresented: modalVisible) {
                modalContent
                    .interactiveDismissDisabled(project.isExporting)
            }
            .onChange(of: undoManager, initial: true) { _, manager in
                project.undoManager = manager
            }
    }

    @ViewBuilder
    private var modalContent: some View {
        // Failure wins: it is only ever set as an export leaves the running
        // state, so the sheet already on screen is the one to replace.
        //
        // About comes last: the commands that open it are disabled while
        // anything else is up, so it can only be overtaken—by a video that
        // was still loading when it opened and then failed—and never overtake.
        if let failure = project.failure {
            FailureSheet(failure: failure) { project.failure = nil }
        } else if project.exportPhase != .idle {
            ExportStatusView(project: project)
        } else {
            AboutView()
        }
    }

    private var panes: some View {
        HStack(spacing: 0) {
            SourceSidebarView(project: project)
            Divider()
            VideoPreviewView(project: project)
                .frame(minWidth: Metrics.minPreviewWidth, maxWidth: .infinity, maxHeight: .infinity)
            SidebarSplitter(
                width: $project.styleSidebarWidth,
                range: Metrics.styleSidebarRange,
                onCommit: { project.persistStyleSidebarWidth() }
            )
            StyleSidebarView(project: project)
        }
        .frame(minWidth: Metrics.minWindowWidth, minHeight: Metrics.minWindowHeight)
    }
}
