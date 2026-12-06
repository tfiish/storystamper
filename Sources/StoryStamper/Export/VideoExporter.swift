import CoreGraphics
import Foundation

/// Orchestrates an export: renders the overlay at the output resolution,
/// invokes FFmpeg to crop, scale, composite, and re-encode, and cleans up
/// after itself.
///
/// FFmpeg encodes into the scratch directory, never straight to the
/// destination. The finished file is moved into place only after FFmpeg exits
/// cleanly, so a cancel, a failure, or a quit leaves nothing behind at the
/// location the user picked—the `defer` below sweeps the partial encode along
/// with the overlay.
enum VideoExporter {
    /// `@concurrent` so the raster, the PNG write, and the wait on FFmpeg stay
    /// off the main actor the caller runs on, even if the package later opts
    /// into running nonisolated `async` functions on their caller's actor.
    @concurrent
    static func export(
        videoInfo: VideoInfo,
        framing: Framing,
        blocks: [OverlayBlock],
        resolution: ExportResolutionChoice,
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard outputURL.standardizedFileURL != videoInfo.url.standardizedFileURL else {
            throw ExportError.wouldOverwriteSource
        }
        guard let ffmpeg = FFmpegService.locateFFmpeg() else {
            throw ExportError.ffmpegNotFound
        }

        // Rendered at the output resolution rather than the source's, so text
        // is rasterized once at the size it will actually be shown at instead
        // of being drawn large and then scaled down with the video. Style
        // sizes are authored against a 1080-wide frame and scaled by the
        // narrow side, and scaling preserves aspect, so the text occupies the
        // same fraction of the frame either way—the preview still matches.
        //
        // Everything from here on is measured against the kept frame, not the
        // source: with a Story slice chosen, the frame is what is exported.
        let cropRect = framing.cropRect(in: videoInfo.displaySize)
        let outputSize = resolution.outputSize(for: cropRect.size)
        let overlays = blocks.compactMap { block -> PlacedOverlay? in
            OverlayRenderer
                .renderBlock(text: block.text, style: block.style, frameSize: outputSize)
                .map { PlacedOverlay(overlay: $0, center: block.center) }
        }
        // No text is fine as long as the frame is doing something: cropping a
        // horizontal clip to vertical is an export in its own right. With
        // neither, the output would be the source re-encoded.
        let isCropping = framing.crops(videoInfo.displaySize)
        guard !overlays.isEmpty || isCropping else { throw ExportError.nothingToExport }

        let session = try ExportScratch.makeSession()
        defer { try? FileManager.default.removeItem(at: session) }

        let stagedURL = session.appendingPathComponent("output.mp4")
        var overlayURL: URL?
        if !overlays.isEmpty {
            guard let canvas = OverlayRenderer.renderFullCanvas(
                overlays: overlays,
                frameSize: outputSize
            ) else {
                throw ExportError.overlayRenderFailed
            }
            let url = session.appendingPathComponent("overlay.png")
            try OverlayRenderer.writePNG(canvas, to: url)
            overlayURL = url
        }

        let useHardware = FFmpegService.supportsVideoToolbox(executable: ffmpeg)
        try await FFmpegService.run(
            executable: ffmpeg,
            arguments: arguments(
                videoURL: videoInfo.url,
                overlayURL: overlayURL,
                outputURL: stagedURL,
                cropTo: isCropping ? cropRect : nil,
                scaleTo: outputSize == cropRect.size ? nil : outputSize,
                useHardwareEncoder: useHardware,
                hasAudio: videoInfo.hasAudio,
                copyAudio: videoInfo.audioIsAAC
            ),
            durationSeconds: videoInfo.duration,
            onProgress: onProgress
        )

        // Checked before the move as well as inside `run`, so a cancel landing
        // in the gap cannot promote a partial encode.
        try Task.checkCancellation()
        try install(stagedURL, at: outputURL)
    }

    /// Moves the finished encode into place. The save panel has already
    /// confirmed any overwrite, so replacing an existing file here is expected.
    ///
    /// An existing file is replaced in one step rather than deleted and then
    /// moved over: if the move failed after the delete, the file being
    /// replaced would already be gone. `replaceItemAt` leaves it untouched
    /// unless the new one is in place.
    ///
    /// It only swaps within one volume, and scratch is on the startup disk,
    /// so an export over a file on an external drive would fail. The encode
    /// is first moved to a replacement directory on the destination's own
    /// volume, which is a copy when the volumes differ, and swapped in from
    /// there.
    private static func install(_ staged: URL, at destination: URL) throws {
        let manager = FileManager.default
        do {
            guard manager.fileExists(atPath: destination.path) else {
                try manager.moveItem(at: staged, to: destination)
                return
            }
            let nearby = try manager.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: destination,
                create: true
            )
            defer { try? manager.removeItem(at: nearby) }
            let replacement = nearby.appendingPathComponent(destination.lastPathComponent)
            try manager.moveItem(at: staged, to: replacement)
            _ = try manager.replaceItemAt(destination, withItemAt: replacement)
        } catch {
            throw ExportError.couldNotSaveOutput(error.localizedDescription)
        }
    }

    /// Builds the FFmpeg argument array. FFmpeg applies rotation metadata
    /// before filters run, so the overlay lands on the upright frame and
    /// portrait videos stay portrait. Because the pixels are now physically
    /// upright, the source's display-matrix side data must be deleted—FFmpeg 7
    /// otherwise carries it into the output, and players would rotate the
    /// frame a second time. The closing crop filter is a no-op for even
    /// dimensions and only exists so the encoder never rejects an odd size.
    ///
    /// Scaling, when asked for, happens before the overlay so the text is
    /// composited at its final size and never resampled. Cropping to a chosen
    /// frame happens before that, so the scaler only ever touches pixels that
    /// are kept—a Story slice of a landscape clip is under a third of the
    /// source, and encodes faster than the whole frame would have.
    ///
    /// With no overlay there is no second input and no overlay filter: the
    /// same chain, minus the one step that had nothing to composite.
    private static func arguments(
        videoURL: URL,
        overlayURL: URL?,
        outputURL: URL,
        cropTo: CGRect?,
        scaleTo: CGSize?,
        useHardwareEncoder: Bool,
        hasAudio: Bool,
        copyAudio: Bool
    ) -> [String] {
        var steps: [String] = []
        if let cropTo {
            steps.append("crop=\(Int(cropTo.width)):\(Int(cropTo.height)):\(Int(cropTo.minX)):\(Int(cropTo.minY))")
        }
        if let scaleTo {
            steps.append("scale=\(Int(scaleTo.width)):\(Int(scaleTo.height)):flags=lanczos")
        }
        let finish = "crop=trunc(iw/2)*2:trunc(ih/2)*2,"
            + "format=yuv420p,sidedata=mode=delete:type=DISPLAYMATRIX[v]"

        let filter: String
        if overlayURL != nil {
            let source = steps.isEmpty
                ? "[0:v]"
                : "[0:v]\(steps.joined(separator: ","))[bg];[bg]"
            filter = source + "[1:v]overlay=0:0:format=auto," + finish
        } else {
            filter = "[0:v]" + (steps + [finish]).joined(separator: ",")
        }

        var args = ["-y", "-nostdin", "-i", videoURL.path]
        if let overlayURL {
            args += ["-i", overlayURL.path]
        }
        args += ["-filter_complex", filter, "-map", "[v]"]

        if hasAudio {
            // The first audio stream only, assumed to be the one the probe
            // judged. The probe asks AVFoundation for its first audio track,
            // and nothing ties FFmpeg's track order to AVFoundation's.
            // A recent iPhone records a second, spatial track (`apac`) beside
            // the stereo AAC; FFmpeg cannot name its codec, and mapping every
            // audio stream handed MP4 one it refuses to write a header for.
            args += ["-map", "0:a:0?"]
        }

        if useHardwareEncoder {
            // Apple's media engine, ~30x faster than libx264 on 4K. q:v is a
            // 0...100 constant-quality scale.
            args += ["-c:v", "h264_videotoolbox", "-q:v", "65"]
        } else {
            args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20"]
        }

        if hasAudio {
            args += copyAudio ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
        } else {
            args += ["-an"]
        }

        args += [
            "-movflags", "+faststart",
            "-progress", "pipe:1",
            "-nostats",
            "-loglevel", "error",
            outputURL.path,
        ]
        return args
    }
}
