import Foundation

/// Wraps a Process so it can cross into a @Sendable cancellation handler,
/// which only ever asks whether it is running and for its process identifier.
private final class ProcessBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
}

/// Splits pipe data into lines. Pipe handlers fire on a background queue, so
/// the buffer is lock-protected.
private final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data, onLine: (String) -> Void) {
        lock.lock()
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let slice = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let line = String(data: slice, encoding: .utf8) {
                lines.append(line)
            }
        }
        lock.unlock()
        // Deliver outside the lock so callers can do real work.
        for line in lines { onLine(line) }
    }
}

private final class DataCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var string: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Locates and runs FFmpeg. All invocations pass argument arrays directly to
/// Process—no shell is involved, so no escaping of user text is ever needed.
enum FFmpegService {
    /// Search order: a binary bundled in the app's Resources (for future
    /// standalone distribution), then common package-manager locations.
    static func locateFFmpeg() -> URL? {
        if let bundled = Bundle.main.url(forResource: "ffmpeg", withExtension: nil),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/opt/local/bin/ffmpeg",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Whether this FFmpeg build offers Apple's hardware H.264 encoder, which
    /// is roughly thirty times faster than libx264 on 4K footage. Costs about
    /// 30 ms to check, which is nothing next to an export.
    static func supportsVideoToolbox(executable: URL) -> Bool {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-hide_banner", "-encoders"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)?.contains("h264_videotoolbox") ?? false
    }

    /// Runs FFmpeg, reporting progress as a 0...1 fraction parsed from the
    /// machine-readable `-progress` stream, which emits roughly twice a
    /// second. Canceling the surrounding Task stops the process.
    static func run(
        executable: URL,
        arguments: [String],
        durationSeconds: Double?,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        let accumulator = LineAccumulator()
        let errorOutput = DataCollector()

        // readabilityHandler delivers data as FFmpeg writes it. (FileHandle's
        // async `bytes` sequence buffers far too aggressively here, which is
        // why progress used to arrive in one late lump.)
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            accumulator.append(chunk) { line in
                guard let duration = durationSeconds, duration > 0 else { return }
                // out_time_ms is misnamed upstream: both keys are microseconds.
                for prefix in ["out_time_us=", "out_time_ms="] where line.hasPrefix(prefix) {
                    if let microseconds = Double(line.dropFirst(prefix.count)) {
                        onProgress(min(max(microseconds / 1_000_000 / duration, 0), 1))
                    }
                }
            }
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            errorOutput.append(chunk)
        }

        let box = ProcessBox(process)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in
                    stdout.fileHandleForReading.readabilityHandler = nil
                    stderr.fileHandleForReading.readabilityHandler = nil
                    // Pick up anything buffered between the last handler call
                    // and exit, so failures always carry their message.
                    errorOutput.append(stderr.fileHandleForReading.readDataToEndOfFile())
                    continuation.resume()
                }
                do {
                    // The cancellation handler below can only stop a process
                    // that is running, so a cancel that arrived during the
                    // overlay render or the encoder probe would otherwise
                    // launch the whole encode with nobody watching it.
                    try Task.checkCancellation()
                    try process.run()
                    // And one that landed between that check and the launch
                    // found nothing to stop, so it is caught here.
                    if Task.isCancelled {
                        stop(box)
                    }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }

            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                throw ExportError.ffmpegFailed(
                    status: process.terminationStatus,
                    detail: String(errorOutput.string.suffix(2000))
                )
            }
        } onCancel: {
            stop(box)
        }
    }

    /// Stops a canceled encode outright. Not `terminate()`: that sends
    /// SIGTERM, which is a request, and FFmpeg 7.1 run with `-nostdin`
    /// answers it by finishing the whole encode and only then exiting. Asking
    /// nicely would buy nothing anyway—a canceled encode is staged in scratch
    /// and deleted, never promoted—and stopping it before this returns means a
    /// quit cannot leave the process running behind the app.
    private static func stop(_ box: ProcessBox) {
        guard box.process.isRunning else { return }
        kill(box.process.processIdentifier, SIGKILL)
    }
}
