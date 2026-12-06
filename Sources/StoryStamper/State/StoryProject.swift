import AppKit
import AVFoundation
import Foundation
import Observation
import UniformTypeIdentifiers

/// The single source of truth for the app: loaded video, playback state, text
/// blocks, selection, and export lifecycle.
@MainActor
@Observable
final class StoryProject {
    /// One window, one project. The app delegate needs to see this state to
    /// guard quitting, so it lives here rather than inside a view's `@State`.
    static let shared = StoryProject()

    static let maxBlocks = 3

    // MARK: - Video

    private(set) var video: VideoInfo?
    let player = AVPlayer()
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0

    /// Which part of the source frame is kept. Chosen per video rather than
    /// remembered: it is a fact about this clip, in the way the text is.
    private(set) var framing = Framing()

    /// The one thing that went wrong, waiting to be shown. Loading and
    /// exporting both land here—see `StoryFailure`.
    var failure: StoryFailure?

    // MARK: - Text blocks

    var blocks: [OverlayBlock] {
        didSet { handleBlocksChange(from: oldValue) }
    }

    /// Index of the block the controls panel edits. Read through
    /// `safeSelectedIndex` so a stale value can never crash after removal.
    var selectedIndex = 0 {
        didSet { persistSelectedStyle() }
    }

    /// True while the Story text field has keyboard focus, so the transport
    /// bar can give up the space bar rather than swallow it mid-sentence.
    var isEditingText = false

    /// Bumped whenever something outside the style sidebar asks for the story
    /// text field—today that is double-clicking a block on the preview. A
    /// count rather than a flag, because the second ask has to register even
    /// though the field is already focused from the first.
    private(set) var textFocusRequests = 0

    /// Bumped whenever a block is selected by name—from the Text menu or the
    /// Block picker. A count for the same reason: naming the block that is
    /// already the target changes no index, and the preview still has to
    /// bring back a selection that a click on the video dropped.
    private(set) var selectionRequests = 0

    var showSafeArea = SettingsStore.loadShowSafeArea() {
        didSet { SettingsStore.save(showSafeArea: showSafeArea) }
    }

    var appearance = SettingsStore.loadAppearance() {
        didSet {
            SettingsStore.save(appearance: appearance)
            appearance.apply()
        }
    }

    var exportResolution = SettingsStore.loadExportResolution() {
        didSet { SettingsStore.save(exportResolution: exportResolution) }
    }

    var exportCompletionAction = SettingsStore.loadExportCompletionAction() {
        didSet { SettingsStore.save(exportCompletionAction: exportCompletionAction) }
    }

    /// Width of the style sidebar, dragged by the splitter beside it. Saved on
    /// drag end rather than on every frame.
    var styleSidebarWidth = SettingsStore.loadStyleSidebarWidth()

    func persistStyleSidebarWidth() {
        SettingsStore.save(styleSidebarWidth: styleSidebarWidth)
    }

    /// Whether the About sheet is showing. On the project because both the
    /// sidebar footer and the menu bar open it, and because it shares the
    /// window's one sheet slot with the export and failures.
    var isShowingAbout = false

    /// Whether a sheet is up: an export running or finished, a failure, or
    /// About. Every menu command that changes the project or opens a sheet
    /// stands down on it, so nothing changes behind a sheet—Command-O during
    /// an export used to load a clip that Export Complete's Clear Video then
    /// cleared instead of the one exported.
    var isModalUp: Bool {
        failure != nil || exportPhase != .idle || isShowingAbout
    }

    private struct CachedRender {
        let signature: Int
        let overlay: RenderedOverlay?
    }

    /// Rendered bitmaps keyed by block id, re-rendered only when a block's
    /// text or style actually changes—drags never trigger a re-render. The
    /// signature is a per-process hash, which is fine because it is only ever
    /// compared against another signature from the same run.
    private var renderCache: [UUID: CachedRender] = [:]
    /// One in-flight render per block, so a burst of keystrokes or a slider
    /// drag replaces its predecessor instead of queueing behind it.
    private var renderTasks: [UUID: Task<Void, Never>] = [:]
    private var lastSavedStyle: OverlayStyle

    // MARK: - Export

    var exportPhase: ExportPhase = .idle
    /// When the current export began, used to estimate time remaining.
    private(set) var exportStartedAt: Date?
    private var exportTask: Task<Void, Never>?
    /// Which export the state above belongs to. A canceled export's task can
    /// still be unwinding when the next one starts, and it must find out that
    /// the sheet and the task handle are no longer its to touch.
    private var exportGeneration = 0
    private var loadTask: Task<Void, Never>?

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    static let allowedExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// The same rule as `allowedExtensions`, in the form the open panel wants,
    /// so a file the panel offers is never one the drop handler would reject.
    static let allowedContentTypes: [UTType] = {
        var types: [UTType] = [.mpeg4Movie, .quickTimeMovie]
        if let m4v = UTType("com.apple.m4v-video") { types.append(m4v) }
        return types
    }()

    init() {
        let style = SettingsStore.loadStyle()
        blocks = [OverlayBlock(style: style)]
        lastSavedStyle = style

        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.currentTime = time.seconds
            }
        }
    }

    /// Undoes what `init` set up. Nothing leaks today, because the app holds
    /// one shared project for its whole life—but that is a fact about the app,
    /// not about this class, and an object that only behaves while it is never
    /// released is a trap laid for the next caller.
    ///
    /// `isolated deinit` is what makes this possible: the class is
    /// `@MainActor`, and an ordinary deinit is nonisolated, so it could not
    /// touch the player or the task table at all.
    isolated deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        cancelRenders()
        undoGroupCloser?.cancel()
        exportTask?.cancel()
        loadTask?.cancel()
    }

    // MARK: - Undo

    /// The window's undo manager, handed over by `MainWindowView`, which is
    /// where `@Environment(\.undoManager)` can see it. Not observed: nothing
    /// on screen is drawn from it.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// A burst of edits of one kind on one block is a single undo step, so
    /// dragging the Size slider is one Command-Z rather than ninety.
    private enum UndoGroup: Equatable {
        case style(UUID)
        case background(UUID)
        case placement(UUID)
        case framePosition
    }

    private var openUndoGroup: UndoGroup?
    private var undoGroupCloser: Task<Void, Never>?
    /// True while an undo or a redo is being applied, so putting state back
    /// does not register itself as a fresh edit.
    private var isRestoring = false

    /// Everything an undo step has to put back. A value type, so holding one
    /// cannot keep a half-torn-down player or render alive.
    private struct Snapshot: Sendable {
        let video: VideoInfo?
        let framing: Framing
        let blocks: [OverlayBlock]
        let selectedIndex: Int
    }

    private func currentSnapshot() -> Snapshot {
        Snapshot(video: video, framing: framing, blocks: blocks, selectedIndex: selectedIndex)
    }

    /// Names the current state and puts it on the stack, for an action that is
    /// about to change it.
    private func registerUndo(_ actionName: String) {
        guard !isRestoring else { return }
        closeUndoGroup()
        pushUndo(actionName, snapshot: currentSnapshot())
    }

    /// Registering an undo *while undoing* is what gives us redo: AppKit puts
    /// anything registered during an undo onto the redo stack instead, so one
    /// mutually recursive registration covers both directions.
    private func pushUndo(_ actionName: String, snapshot: Snapshot) {
        guard let undoManager else { return }
        undoManager.setActionName(actionName)
        undoManager.registerUndo(withTarget: self) { project in
            MainActor.assumeIsolated {
                let inverse = project.currentSnapshot()
                project.restore(snapshot)
                project.pushUndo(actionName, snapshot: inverse)
            }
        }
    }

    private func restore(_ snapshot: Snapshot) {
        isRestoring = true
        defer { isRestoring = false }
        closeUndoGroup()

        if snapshot.video?.url != video?.url {
            if let restored = snapshot.video {
                adopt(restored)
            } else {
                clearVideo()
            }
        }
        // After the video, because adopting one resets the frame to that
        // video's default, and before the blocks, because text is sized
        // against the frame.
        framing = snapshot.framing
        // Assigning `blocks` re-renders through `handleBlocksChange`, so the
        // preview catches up without a second pass here.
        blocks = snapshot.blocks
        selectedIndex = clampedBlockIndex(snapshot.selectedIndex)
    }

    /// Classifies what an edit actually changed, so the right thing lands on
    /// the stack. Structural changes register themselves at the call site,
    /// where the action has a name; typing is deliberately left alone, because
    /// the text editor keeps its own undo and two stacks over one field is
    /// worse than one.
    private func registerUndoForEdit(from oldBlocks: [OverlayBlock]) {
        guard !isRestoring, undoManager != nil else { return }
        // Identity, not just count: clearing a video also swaps the single
        // block for a fresh one, and that step is registered by its own name.
        guard oldBlocks.map(\.id) == blocks.map(\.id) else { return }

        var group: UndoGroup?
        var actionName = ""
        for (old, new) in zip(oldBlocks, blocks) where old != new {
            if old.style != new.style, old.style.differsOnlyInBackground(from: new.style) {
                // Named for the section the edit was made in. The background
                // lives in the same style value as the text, so without this
                // its slider read "Undo Text Style" from under Text Background.
                group = .background(new.id)
                actionName = "Text Background"
            } else if old.style != new.style {
                group = .style(new.id)
                actionName = "Text Style"
            } else if old.center != new.center {
                group = .placement(new.id)
                actionName = "Move Block"
            } else {
                closeUndoGroup()
                return
            }
        }

        guard let group else { return }
        if openUndoGroup != group {
            pushUndo(actionName, snapshot: Snapshot(video: video, framing: framing, blocks: oldBlocks, selectedIndex: selectedIndex))
            openUndoGroup = group
        }
        scheduleUndoGroupClose()
    }

    /// A group stays open until the edits stop. Restarting the timer per edit
    /// mirrors `scheduleRender`, and costs the same: one task, replaced.
    private func scheduleUndoGroupClose() {
        undoGroupCloser?.cancel()
        undoGroupCloser = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Motion.undoCoalesce))
            guard !Task.isCancelled else { return }
            self?.openUndoGroup = nil
        }
    }

    private func closeUndoGroup() {
        undoGroupCloser?.cancel()
        undoGroupCloser = nil
        openUndoGroup = nil
    }

    // MARK: - Framing

    /// The frame blocks are placed in and text is sized against: the source,
    /// or the slice of it that is kept. Nil without a video.
    var frameSize: CGSize? {
        video.map { framing.frameSize(for: $0.displaySize) }
    }

    /// Whether the Story frame would trim anything off the loaded video. A
    /// clip that is already 9:16 or narrower has no slice to choose.
    var canChooseFrame: Bool {
        video.map { Framing.canCrop($0.displaySize) } ?? false
    }

    /// Whether the chosen frame actually trims the loaded video. True is
    /// enough to export on its own: turning a horizontal clip vertical is a
    /// finished job whether or not anything is written on it.
    var isCropping: Bool {
        video.map { framing.crops($0.displaySize) } ?? false
    }

    var frameAspect: FrameAspectChoice {
        get { framing.aspect }
        set {
            guard newValue != framing.aspect else { return }
            registerUndo("Frame")
            framing.aspect = newValue
            // The frame changed size, so every block is drawn again at it.
            refreshOverlays()
        }
    }

    /// Where the Story slice sits across the source. Sliding it never
    /// re-renders text: the slice moves, but its size does not.
    var framePosition: Double {
        get { framing.position }
        set {
            let clamped = min(max(newValue, Framing.positionRange.lowerBound), Framing.positionRange.upperBound)
            guard clamped != framing.position else { return }
            registerFramePositionUndo()
            framing.position = clamped
        }
    }

    /// One slider drag is one Command-Z, the same bargain a style slider gets.
    private func registerFramePositionUndo() {
        guard !isRestoring, undoManager != nil else { return }
        if openUndoGroup != .framePosition {
            pushUndo("Frame Position", snapshot: currentSnapshot())
            openUndoGroup = .framePosition
        }
        scheduleUndoGroupClose()
    }

    // MARK: - Block management

    /// The selected block's index, always in range, so a stale value can
    /// never crash after removal. Read this rather than `selectedIndex`
    /// wherever the answer indexes `blocks`.
    var safeSelectedIndex: Int {
        clampedBlockIndex(selectedIndex)
    }

    private func clampedBlockIndex(_ index: Int) -> Int {
        min(max(index, 0), blocks.count - 1)
    }

    var selectedBlock: OverlayBlock {
        get { blocks[safeSelectedIndex] }
        set { blocks[safeSelectedIndex] = newValue }
    }

    /// Selects a block and asks for the caret in the field that holds its
    /// text. Double-clicking anything editable opens it for editing, and the
    /// text on the preview is the most editable thing in the window.
    func beginEditingText(blockIndex: Int) {
        selectedIndex = clampedBlockIndex(blockIndex)
        textFocusRequests += 1
    }

    /// Selects a block by name. The menu and the Block picker come through
    /// here rather than setting `selectedIndex`, so asking for the block that
    /// is already selected still counts as asking.
    func selectBlock(_ blockIndex: Int) {
        selectedIndex = clampedBlockIndex(blockIndex)
        selectionRequests += 1
    }

    func overlay(for block: OverlayBlock) -> RenderedOverlay? {
        renderCache[block.id]?.overlay
    }

    /// Text blocks only make sense against a loaded video, since placement is
    /// relative to its frame.
    var canAddBlock: Bool {
        video != nil && blocks.count < Self.maxBlocks
    }

    /// More than one block: the test for picking between them in the Block
    /// picker, and for drawing the preview's ring without focus.
    var hasSeveralBlocks: Bool {
        blocks.count > 1
    }

    /// The last block stays, so there is always something to type into. The
    /// same fact as `hasSeveralBlocks`, named for the question being asked.
    var canRemoveBlock: Bool {
        hasSeveralBlocks
    }

    var hasStoryText: Bool {
        blocks.contains(where: \.hasText)
    }

    /// Adds a block inheriting the current block's style, dropped into
    /// whichever third of the frame sits farthest from the existing blocks.
    func addBlock() {
        guard canAddBlock else { return }
        registerUndo("Add Block")
        let slots: [Double] = [0.2, 0.5, 0.8]
        let taken = blocks.map(\.center.y)
        let distance: (Double) -> Double = { slot in
            taken.map { abs($0 - slot) }.min() ?? 1
        }
        let vertical = slots.max { distance($0) < distance($1) } ?? 0.5
        blocks.append(OverlayBlock(style: selectedBlock.style, center: CGPoint(x: 0.5, y: vertical)))
        selectedIndex = blocks.count - 1
    }

    private func removeSelectedBlock() {
        guard canRemoveBlock else { return }
        registerUndo("Remove Block")
        blocks.remove(at: safeSelectedIndex)
        selectedIndex = 0
    }

    /// Whether Clear Text has anything to clear. Whitespace counts as nothing
    /// to see, the same judgment `hasText` makes for rendering.
    var canClearText: Bool {
        selectedBlock.hasText
    }

    /// Empties the selected block, keeping the block and its styling. Named
    /// and registered rather than left to the text editor's own undo, because
    /// this arrives from outside the field—the editor never sees the edit and
    /// so cannot put it back.
    func clearSelectedText() {
        guard canClearText else { return }
        registerUndo("Clear Text")
        selectedBlock.text = ""
    }

    /// The Delete key over the preview. With more than one block it removes
    /// the selected one; at the last block there is nothing to remove, so it
    /// empties that block instead of leaving the app with nothing to select.
    /// Returns whether it did anything, so the key can fall through untouched
    /// when it would not.
    @discardableResult
    func deleteSelectedBlock() -> Bool {
        if canRemoveBlock {
            removeSelectedBlock()
            return true
        }
        guard canClearText else { return false }
        clearSelectedText()
        return true
    }

    /// Moves the selected block by a step in normalized coordinates, clamped
    /// the same way a drag is, so the keyboard and the mouse cannot put a
    /// block anywhere the other could not.
    func nudgeSelectedBlock(dx: CGFloat, dy: CGFloat) {
        guard let frameSize else { return }
        let index = safeSelectedIndex
        guard let overlay = overlay(for: blocks[index]) else { return }
        let current = blocks[index].center
        blocks[index].center = OverlayRenderer.clampedCenter(
            CGPoint(x: current.x + dx, y: current.y + dy),
            blockSize: overlay.pixelSize,
            frameSize: frameSize
        )
    }

    private func handleBlocksChange(from oldBlocks: [OverlayBlock]) {
        registerUndoForEdit(from: oldBlocks)
        refreshOverlays()
        persistSelectedStyle()
    }

    /// What carries to the next launch is the *selected* block's style, which
    /// is a rule that can be stated in one sentence. Selection changes reach
    /// this too, so switching blocks and quitting keeps what is on screen
    /// rather than what was last typed into.
    private func persistSelectedStyle() {
        let style = selectedBlock.style
        guard style != lastSavedStyle else { return }
        SettingsStore.save(style: style)
        lastSavedStyle = style
    }

    /// Rasterizing a block is proportional to the video's resolution—on 4K
    /// footage it is a bitmap several thousand pixels wide—so it happens off
    /// the main actor and after a short coalescing delay. Typing a caption and
    /// dragging a slider are the two hottest paths in the app, and neither can
    /// afford to block on drawing text.
    private func refreshOverlays() {
        guard let frameSize else {
            cancelRenders()
            renderCache = [:]
            return
        }

        let live = Set(blocks.map(\.id))
        for (id, task) in renderTasks where !live.contains(id) {
            task.cancel()
            renderTasks[id] = nil
        }

        var kept: [UUID: CachedRender] = [:]
        for block in blocks {
            let signature = signature(for: block, frameSize: frameSize)
            if let cached = renderCache[block.id], cached.signature == signature {
                kept[block.id] = cached
                continue
            }
            // Hold the previous bitmap while the new one is drawn, so the
            // preview never blinks empty between keystrokes.
            kept[block.id] = renderCache[block.id]
            scheduleRender(block, signature: signature, frameSize: frameSize)
        }
        renderCache = kept
    }

    private func signature(for block: OverlayBlock, frameSize: CGSize) -> Int {
        var hasher = Hasher()
        hasher.combine(block.text)
        hasher.combine(block.style)
        hasher.combine(frameSize.width)
        hasher.combine(frameSize.height)
        return hasher.finalize()
    }

    private func scheduleRender(_ block: OverlayBlock, signature: Int, frameSize: CGSize) {
        renderTasks[block.id]?.cancel()
        let id = block.id
        let text = block.text
        let style = block.style
        renderTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Motion.renderCoalesce))
            guard !Task.isCancelled else { return }
            let overlay = await Task.detached(priority: .userInitiated) {
                OverlayRenderer.renderBlock(text: text, style: style, frameSize: frameSize)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.renderTasks[id] != nil else { return }
                self.renderCache[id] = CachedRender(signature: signature, overlay: overlay)
                self.renderTasks[id] = nil
            }
        }
    }

    private func cancelRenders() {
        renderTasks.values.forEach { $0.cancel() }
        renderTasks = [:]
    }

    // MARK: - Destructive actions

    /// Every path that discards a video or a block goes through one of these
    /// two requests, and the private half of each is where the undo step is
    /// registered. That is why `clearVideo` and `removeSelectedBlock` stay
    /// private: a caller reaching past them would throw away typed text with
    /// no way back.
    ///
    /// There is no confirmation prompt any more, and deliberately so. A
    /// warning and an undo stack are two answers to the same question, and the
    /// prompt was the worse one—it charged a click on the app's most common
    /// path for a mistake that Command-Z now takes back completely.
    func requestClearVideo() {
        guard video != nil else { return }
        clearVideo()
    }

    func requestRemoveSelectedBlock() {
        guard canRemoveBlock else { return }
        removeSelectedBlock()
    }

    // MARK: - Loading

    /// Prompts for a video. Lives here rather than beside a view because the
    /// drop prompt, the sidebar's Replace Video button, and the File menu all
    /// reach it.
    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.allowedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        // Matches the command that opened it, which is state-dependent: Open
        // Video with nothing loaded, Replace Video otherwise. One action, one
        // name, wherever it is reached from—the drop screen's Browse is the
        // recorded exception, in DEVELOPING.md.
        panel.title = video == nil ? "Open Video" : "Replace Video"
        if panel.runModal() == .OK, let url = panel.url {
            loadVideo(from: url)
        }
    }

    func loadVideo(from url: URL) {
        guard Self.isAcceptableVideo(url: url) else {
            failure = StoryFailure(loading: .unsupportedType)
            return
        }
        loadTask?.cancel()
        loadTask = Task {
            do {
                let info = try await VideoInfo.probe(url: url)
                // A second drop landing while this probe ran wins; this one
                // must not overwrite it on the way out.
                try Task.checkCancellation()
                adopt(info)
            } catch is CancellationError {
                // Superseded by a newer load; leave the newer one alone.
            } catch let error as VideoInfo.ProbeError {
                failure = StoryFailure(loading: error)
            } catch {
                failure = StoryFailure(loading: .unreadable(error.localizedDescription))
            }
        }
    }

    /// Takes on an already probed video. Undoing a clear comes back through
    /// here rather than through `loadVideo`, because the probe's answer is
    /// state we still hold—making the user wait for it again would be work
    /// done twice for a result that cannot have changed.
    private func adopt(_ info: VideoInfo) {
        pause()
        video = info
        framing = .initial(for: info.displaySize)
        player.replaceCurrentItem(with: AVPlayerItem(asset: AVURLAsset(url: info.url)))
        currentTime = 0
        installLoopObserver()
        refreshOverlays()
    }

    static func isAcceptableVideo(url: URL) -> Bool {
        allowedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Clears the video and returns to the drop screen, resetting the story
    /// text back to a single empty block. Styling carries over, since those
    /// settings are meant to persist.
    private func clearVideo() {
        registerUndo("Clear Video")
        pause()
        loadTask?.cancel()
        loadTask = nil
        player.replaceCurrentItem(with: nil)
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        video = nil
        framing = Framing()
        currentTime = 0
        cancelRenders()
        // Setting `blocks` after `video` is already nil clears the render
        // cache through `handleBlocksChange`.
        blocks = [OverlayBlock(style: selectedBlock.style)]
        selectedIndex = 0
    }

    /// Loops playback at the end, matching how a Story behaves in Instagram.
    private func installLoopObserver() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let item = self.player.currentItem else { return }
                item.seek(to: .zero, completionHandler: nil)
                if self.isPlaying {
                    self.player.play()
                }
            }
        }
    }

    // MARK: - Playback

    func togglePlayback() {
        guard video != nil else { return }
        if isPlaying {
            player.pause()
        } else {
            player.play()
        }
        isPlaying.toggle()
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
    }

    // MARK: - Export

    /// Whether an export would change anything: text to stamp, a frame to
    /// crop to, or both. A video with neither would come out as a re-encode
    /// of itself, which is not worth a button.
    var hasSomethingToExport: Bool {
        hasStoryText || isCropping
    }

    /// Deliberately independent of the preview's render cache: whether there
    /// is something to export is a fact about the text and the frame, not
    /// about whether a bitmap has finished drawing. The exporter rasterizes
    /// its own overlay at the output resolution anyway.
    var canExport: Bool {
        video != nil && hasSomethingToExport && exportTask == nil && !isModalUp
    }

    var isExporting: Bool {
        if case .exporting = exportPhase { return true }
        return false
    }

    /// Prompts for a destination, then runs the export off the main actor.
    func beginExport() {
        guard let video, hasSomethingToExport else { return }
        let blocks = self.blocks
        let framing = self.framing
        let resolution = exportResolution
        pause()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = video.url.deletingPathExtension().lastPathComponent + "-story.mp4"
        panel.title = "Export Video"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        exportGeneration += 1
        let generation = exportGeneration
        exportPhase = .exporting(progress: 0)
        exportStartedAt = Date()
        exportTask = Task { [weak self] in
            var phase = ExportPhase.idle
            var failure: StoryFailure?
            do {
                try await VideoExporter.export(
                    videoInfo: video,
                    framing: framing,
                    blocks: blocks,
                    resolution: resolution,
                    outputURL: outputURL
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.reportExportProgress(progress, generation: generation)
                    }
                }
                phase = .completed(outputURL)
            } catch is CancellationError {
                // Canceled: back to idle, with nothing to report.
            } catch {
                // The sheet showing progress becomes the sheet showing why it
                // stopped, in place—see `MainWindowView`.
                failure = StoryFailure(exporting: error)
            }
            self?.concludeExport(phase: phase, failure: failure, generation: generation)
        }
    }

    /// Progress from an export's FFmpeg run, dropped unless that export is
    /// still the one on screen.
    private func reportExportProgress(_ progress: Double, generation: Int) {
        guard generation == exportGeneration, isExporting else { return }
        exportPhase = .exporting(progress: progress)
    }

    /// The one place an export task writes its outcome—finished, canceled, or
    /// failed alike—and only while it is still the current export. A task
    /// that was canceled has already had its state cleared by `cancelExport`,
    /// and by the time it unwinds that state may belong to the next export.
    private func concludeExport(phase: ExportPhase, failure: StoryFailure?, generation: Int) {
        guard generation == exportGeneration else { return }
        exportPhase = phase
        exportTask = nil
        if let failure {
            self.failure = failure
        }
    }

    func cancelExport() {
        // Retiring the generation is what stops the canceled task from
        // writing anything on its way out, including a late Export Complete.
        exportGeneration += 1
        exportTask?.cancel()
        exportTask = nil
        exportPhase = .idle
    }

    func finishExport() {
        exportPhase = .idle
    }

    /// Done, then Clear Video, as one click. The export is already on disk and
    /// the original was never written to, so this discards only what is on
    /// screen—and it goes through `requestClearVideo`, so Command-Z brings
    /// the clip and its text back like any other clear.
    func finishExportAndClearVideo() {
        finishExport()
        requestClearVideo()
    }

    func showExportInFinder() {
        if case .completed(let url) = exportPhase {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
