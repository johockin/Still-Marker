import AppKit
import Foundation
import Darwin
import ImageIO

/// A single lock owns launch/cancel/resume races. Dedicated readers drain both pipes
/// before exit completion; cancellation never waits for a blocked pipe reader.
private final class SubprocessState: @unchecked Sendable {
    let process = Process()
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Int32, Data, Data), Error>?
    private var terminalError: Error?
    private var finished = false
    func launch(url: URL, arguments: [String], timeout: TimeInterval,
                continuation: CheckedContinuation<(Int32, Data, Data), Error>) {
        lock.lock()
        if let error = terminalError { lock.unlock(); continuation.resume(throwing: error); return }
        self.continuation = continuation
        let output = Pipe(), errors = Pipe()
        process.executableURL = url; process.arguments = arguments
        process.standardOutput = output; process.standardError = errors
        do { try process.run() } catch {
            finished = true; self.continuation = nil; lock.unlock()
            continuation.resume(throwing: VideoProcessingError.frameExtractionFailed(error.localizedDescription)); return
        }
        lock.unlock()
        let group = DispatchGroup()
        let buffers = ProcessBuffers()
        group.enter()
        DispatchQueue.global().async { buffers.setOutput(output.fileHandleForReading.readDataToEndOfFile()); group.leave() }
        group.enter()
        DispatchQueue.global().async { buffers.setError(errors.fileHandleForReading.readDataToEndOfFile()); group.leave() }
        DispatchQueue.global().async {
            self.process.waitUntilExit()
            group.wait()
            self.finish(.success((self.process.terminationStatus, buffers.output, buffers.error)))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            self.stop(VideoProcessingError.ffmpegTimedOut("The process exceeded \(timeout) seconds."))
        }
    }
    func stop(_ error: Error) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        terminalError = error; finished = true
        let pending = continuation; continuation = nil
        let pid = process.isRunning ? process.processIdentifier : nil
        if pid != nil { process.terminate() }
        lock.unlock()
        // Do not return to scratch-directory cleanup while FFmpeg can still write.
        // Cancellation remains bounded by the SIGKILL deadline below.
        if pid != nil {
            DispatchQueue.global().async {
                self.process.waitUntilExit()
                pending?.resume(throwing: error)
            }
        } else {
            pending?.resume(throwing: error)
        }
        // A process ignoring SIGTERM must not retain the readers indefinitely.
        if let pid {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                if self.process.isRunning { kill(pid, SIGKILL) }
            }
        }
    }
    private func finish(_ result: Result<(Int32, Data, Data), Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true; let pending = continuation; continuation = nil
        lock.unlock(); pending?.resume(with: result)
    }
}
private final class ProcessBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data(), stderr = Data()
    func setOutput(_ data: Data) { lock.lock(); stdout = data; lock.unlock() }
    func setError(_ data: Data) { lock.lock(); stderr = data; lock.unlock() }
    var output: Data { lock.lock(); defer { lock.unlock() }; return stdout }
    var error: Data { lock.lock(); defer { lock.unlock() }; return stderr }
}

public actor FFmpegProcessor: VideoProcessing {
    private let executableURL: URL?
    private let probeURL: URL?
    private let processTimeout: TimeInterval
    public init(executableURL: URL? = FFmpegLocator.resolve(), processTimeout: TimeInterval = 30, probeURL: URL? = nil) {
        self.executableURL = executableURL
        self.probeURL = probeURL ?? executableURL?.deletingLastPathComponent().appendingPathComponent("ffprobe")
        self.processTimeout = processTimeout.isFinite && processTimeout > 0 ? processTimeout : 30
    }
    public nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { FrameSchedule.adaptiveInterval(forDuration: duration) }
    public func invalidateCache(for videoURL: URL? = nil) {}
    public static func parseDuration(fromStderr text: String) -> Double? {
        guard let range = text.range(of: #"Duration:\s*\d+:\d{2}:\d{2}(?:\.\d+)?(?=\s|,|$)"#, options: .regularExpression) else { return nil }
        let fields = text[range].replacingOccurrences(of: "Duration:", with: "").trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard fields.count == 3, let h = Double(fields[0]), let m = Double(fields[1]), let s = Double(fields[2]),
              m < 60, s < 60 else { return nil }
        let duration = h * 3600 + m * 60 + s
        return duration.isFinite && duration > 0 ? duration : nil
    }
    private func run(_ arguments: [String], timeout: TimeInterval = 30, executable: URL? = nil) async throws -> (Int32, Data, Data) {
        try Task.checkCancellation()
        guard let executableURL = executable ?? executableURL, FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw VideoProcessingError.ffmpegNotFound
        }
        let state = SubprocessState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.launch(url: executableURL, arguments: (executable == nil ? ["-nostdin"] : []) + arguments, timeout: min(timeout, processTimeout), continuation: continuation)
            }
        } onCancel: { state.stop(CancellationError()) }
    }
    /// Primaries determine the gamut; transfer is a fallback for incomplete tags.
    /// This assigns a profile to decoded RGB samples; it does not tone-map HDR.
    public static func colorSpace(colorPrimaries: String?, colorTransfer: String?) -> CGColorSpace {
        func name(_ tag: String?) -> CFString? {
            switch tag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "bt709": return CGColorSpace.itur_709
            case "smpte432", "display p3", "display-p3", "display_p3": return CGColorSpace.displayP3
            case "bt2020", "bt2020-10", "bt2020-12": return CGColorSpace.itur_2020
            default: return nil
            }
        }
        return CGColorSpace(name: name(colorPrimaries) ?? name(colorTransfer) ?? CGColorSpace.sRGB)!
    }
    private func sourceColorSpace(_ videoURL: URL) async throws -> CGColorSpace {
        guard let probeURL, FileManager.default.isExecutableFile(atPath: probeURL.path) else {
            return Self.colorSpace(colorPrimaries: nil, colorTransfer: nil)
        }
        do {
            let (status, data, _) = try await run(["-v", "error", "-select_streams", "v:0",
                "-show_entries", "stream=color_primaries,color_transfer", "-of", "json", videoURL.path],
                timeout: 10, executable: probeURL)
            try Task.checkCancellation()
            struct Probe: Decodable {
                struct Stream: Decodable { let color_primaries: String?; let color_transfer: String? }
                let streams: [Stream]
            }
            let stream = status == 0 ? (try? JSONDecoder().decode(Probe.self, from: data))?.streams.first : nil
            return Self.colorSpace(colorPrimaries: stream?.color_primaries, colorTransfer: stream?.color_transfer)
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return Self.colorSpace(colorPrimaries: nil, colorTransfer: nil)
        }
    }
    // Materialize pixels before the extraction scratch directory is removed.
    private func taggedImage(at url: URL, colorSpace: CGColorSpace) throws -> NSImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let tagged = decoded.copy(colorSpace: colorSpace) else {
            throw VideoProcessingError.frameExtractionFailed("Invalid output image")
        }
        return ImageUtilities.nsImage(from: tagged)
    }
    public func getVideoDuration(videoURL: URL) async throws -> Double {
        let (_, _, stderr) = try await run(["-i", videoURL.path], timeout: 10)
        try Task.checkCancellation()
        let detail = String(decoding: stderr, as: UTF8.self)
        guard let duration = Self.parseDuration(fromStderr: detail) else {
            throw VideoProcessingError.invalidDuration(String(detail.suffix(280)))
        }
        return duration
    }
    private func extract(from videoURL: URL, at timestamp: Double, to outputURL: URL, preview: Bool) async throws {
        guard timestamp.isFinite, timestamp >= 0 else { throw VideoProcessingError.frameExtractionFailed("Invalid timestamp") }
        let encoding = preview ? ["-q:v", "2", "-vf", "scale=1920:1080:force_original_aspect_ratio=decrease"] : ["-c:v", "png"]
        let (status, _, stderr) = try await run(["-ss", String(timestamp), "-i", videoURL.path, "-map", "0:v:0", "-frames:v", "1"] + encoding + ["-y", outputURL.path])
        try Task.checkCancellation()
        guard status == 0 else { throw VideoProcessingError.frameExtractionFailed(String(String(decoding: stderr, as: UTF8.self).suffix(280))) }
    }
    public func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("StillMarkerDecode-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("frame.png")
        try await extract(from: videoURL, at: timestamp, to: url, preview: false)
        return try taggedImage(at: url, colorSpace: await sourceColorSpace(videoURL))
    }
    public func extractFrames(from videoURL: URL, offset: Double = 0, density: ExtractionDensity = .auto, sessionDirectory: URL,
                              onFrame: (@Sendable (Frame) -> Void)? = nil,
                              progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        progressCallback(0, "Analyzing video...")
        let duration = try await getVideoDuration(videoURL: videoURL)
        let colorSpace = try await sourceColorSpace(videoURL)
        let times = FrameSchedule.timestamps(duration: duration, offset: offset, interval: density.interval(forDuration: duration))
        let scratch = sessionDirectory.appendingPathComponent("scratch-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var frames: [Frame] = []; var skipped = 0
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            do {
                let scratchURL = scratch.appendingPathComponent("frame.jpg")
                try await extract(from: videoURL, at: time, to: scratchURL, preview: true)
                let image = try taggedImage(at: scratchURL, colorSpace: colorSpace)
                let id = UUID()
                let url = Frame.createTempImageURL(for: id, in: sessionDirectory)
                guard let data = ImageUtilities.encodeImageData(nsImage: image, format: .jpeg) else {
                    throw VideoProcessingError.frameExtractionFailed("Could not encode preview")
                }
                try data.write(to: url, options: .atomic)
                let frame = Frame(id: id, timestamp: time, thumbnail: image.resizedToFit(maxSize: CGSize(width: 200, height: 112)), fullImageURL: url)
                try Task.checkCancellation()
                frames.append(frame); onFrame?(frame)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                skipped += 1
            }
            progressCallback(Double(index + 1) / Double(times.count), "Extracting frame \(index + 1) of \(times.count)...")
        }
        try Task.checkCancellation()
        guard !frames.isEmpty else { throw VideoProcessingError.noFramesExtracted }
        return ExtractionResult(frames: frames, attemptedCount: times.count, skippedCount: skipped, backend: .ffmpeg, sessionDirectory: sessionDirectory)
    }
}
