import CoreGraphics
import Foundation

/// Headless end-to-end export used during development:
///     StoryStamper --smoke-export input.mp4 output.mp4 ["Story text"]
///                  [--source-resolution] [--story-frame[=position]] [--no-text]
/// Exercises probe, render, and FFmpeg exactly as the UI does. Without
/// `--source-resolution` the export is fitted to the Story size, which is
/// what the app itself defaults to.
///
/// `--story-frame` crops to the 9:16 slice the Frame picker offers, centered
/// unless a position from 0 (left) to 1 (right) follows the equals sign.
/// Without it the whole source is kept, whatever the app would have opened
/// that clip on—a flag that is absent should not crop anything.
///
/// `--no-text` exports with no blocks at all, which only succeeds alongside a
/// frame that crops: the crop-only export, with no overlay input to FFmpeg.
///
/// Every phase is timed. Rule zero in DEVELOPING.md asks for a measurement
/// before any change that might cost speed, and this is where that number
/// comes from—"it only adds a few milliseconds" is not a measurement.
enum SmokeTest {
    static func run(arguments: [String]) {
        guard let flagIndex = arguments.firstIndex(of: "--smoke-export"),
              arguments.count > flagIndex + 2 else {
            fputs("Usage: StoryStamper --smoke-export input output [text] [--source-resolution] [--story-frame[=position]] [--no-text]\n", stderr)
            exit(2)
        }
        let inputURL = URL(fileURLWithPath: arguments[flagIndex + 1])
        let outputURL = URL(fileURLWithPath: arguments[flagIndex + 2])
        // A flag in the text slot is a flag, not a caption reading
        // "--story-frame".
        let text = arguments.count > flagIndex + 3 && !arguments[flagIndex + 3].hasPrefix("--")
            ? arguments[flagIndex + 3]
            : "Smoke test:\nIt's 100% \"working\"—émojis too 🎉"
        let resolution: ExportResolutionChoice = arguments.contains("--source-resolution") ? .source : .story

        let stampText = !arguments.contains("--no-text")

        let frameFlag = "--story-frame"
        var framing = Framing()
        if let argument = arguments.first(where: { $0 == frameFlag || $0.hasPrefix(frameFlag + "=") }) {
            framing.aspect = .story
            if argument != frameFlag {
                guard let position = Double(argument.dropFirst(frameFlag.count + 1)),
                      Framing.positionRange.contains(position) else {
                    fputs("SMOKE FAIL: \(frameFlag) takes a position from 0 to 1\n", stderr)
                    exit(2)
                }
                framing.position = position
            }
        }

        Task.detached {
            let clock = ContinuousClock()
            let started = clock.now
            do {
                var mark = clock.now
                let info = try await VideoInfo.probe(url: inputURL)
                let audio = info.hasAudio ? (info.audioIsAAC ? "aac, copied" : "re-encoded") : "none"
                // Same formatters the interface uses, with an ASCII separator
                // for the terminal, so a size or a rate can never read one way
                // here and another in the sidebar for the same file.
                let rate = info.frameRateText ?? "unknown"
                print("probe:    \(VideoInfo.dimensions(info.displaySize, separator: "x")), \(String(format: "%.2f", info.duration))s, \(rate) fps, audio: \(audio)  [\(elapsed(from: mark, clock: clock))]")

                let cropRect = framing.cropRect(in: info.displaySize)
                if framing.crops(info.displaySize) {
                    print("frame:    \(VideoInfo.dimensions(cropRect.size, separator: "x")) at x=\(Int(cropRect.minX))  (\(framing.aspect.displayName))")
                } else if framing.aspect == .story {
                    print("frame:    whole source  (already 9:16 or narrower)")
                }

                let outputSize = resolution.outputSize(for: cropRect.size)
                print("output:   \(VideoInfo.dimensions(outputSize, separator: "x"))  (\(resolution.displayName))")

                // A second, differently styled block exercises multi-block
                // compositing on every smoke run.
                var secondStyle = OverlayStyle()
                secondStyle.fontSize = 44
                secondStyle.backgroundEnabled = false
                let blocks = stampText ? [
                    OverlayBlock(text: text, style: OverlayStyle(), center: CGPoint(x: 0.5, y: 0.72)),
                    OverlayBlock(text: "Second block ✓", style: secondStyle, center: CGPoint(x: 0.5, y: 0.18)),
                ] : []

                if stampText {
                    mark = clock.now
                    guard let sample = OverlayRenderer.renderBlock(text: text, style: OverlayStyle(), frameSize: outputSize) else {
                        fputs("SMOKE FAIL: overlay render returned nil\n", stderr)
                        exit(1)
                    }
                    print("render:   \(VideoInfo.dimensions(sample.pixelSize, separator: "x")) px  [\(elapsed(from: mark, clock: clock))]")
                } else {
                    print("render:   none  (--no-text)")
                }

                mark = clock.now
                try await VideoExporter.export(
                    videoInfo: info,
                    framing: framing,
                    blocks: blocks,
                    resolution: resolution,
                    outputURL: outputURL
                ) { progress in
                    print(String(format: "progress: %3.0f%%", progress * 100))
                }
                print("export:   [\(elapsed(from: mark, clock: clock))]")
                print("SMOKE OK: \(outputURL.path)  [total \(elapsed(from: started, clock: clock))]")
                exit(0)
            } catch {
                fputs("SMOKE FAIL: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        dispatchMain()
    }

    private static func elapsed(from mark: ContinuousClock.Instant, clock: ContinuousClock) -> String {
        let seconds = Double((clock.now - mark).components.attoseconds) / 1e18
            + Double((clock.now - mark).components.seconds)
        return String(format: "%.2fs", seconds)
    }
}
