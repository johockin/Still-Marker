import AppKit
import AVFoundation
import Foundation

public actor AVFoundationProcessor: VideoProcessing {
    private var cachedGenerator: AVAssetImageGenerator?
    private var cachedAsset: AVURLAsset?
    private var cachedVideoURL: URL?
    private var cachedGeneratorInUse = false
    public init() {}
    public nonisolated func adaptiveInterval(forDuration duration: Double) -> Double {
        FrameSchedule.adaptiveInterval(forDuration: duration)
    }
    public func invalidateCache(for videoURL: URL? = nil) {
        guard videoURL == nil || cachedVideoURL == videoURL else { return }
        if !cachedGeneratorInUse {
            cachedGenerator?.cancelAllCGImageGeneration()
        }
        cachedGenerator = nil; cachedAsset = nil; cachedVideoURL = nil
    }
    public func getVideoDuration(videoURL: URL) async throws -> Double {
        try Task.checkCancellation()
        do {
            let duration = try await AVURLAsset(url: videoURL).load(.duration).seconds
            try Task.checkCancellation()
            guard duration.isFinite, duration > 0 else { throw VideoProcessingError.invalidDuration(videoURL.lastPathComponent) }
            return duration
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw VideoProcessingError.invalidDuration(error.localizedDescription)
        }
    }
    public func extractFrames(from videoURL: URL, offset: Double = 0, sessionDirectory: URL,
                              onFrame: (@Sendable (Frame) -> Void)? = nil,
                              progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        return try await extractFrames(from: videoURL, offset: offset, sessionDirectory: sessionDirectory,
                                           density: .auto, onFrame: onFrame, progressCallback: progressCallback)
    }
    public func extractFrames(from videoURL: URL, offset: Double = 0, sessionDirectory: URL, density: ExtractionDensity,
                              onFrame: (@Sendable (Frame) -> Void)? = nil,
                              progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        progressCallback(0, "Analyzing video...")
        let duration = try await getVideoDuration(videoURL: videoURL)
        let timestamps = FrameSchedule.timestamps(duration: duration, offset: offset, interval: density.interval(forDuration: duration))
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1080)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        return try await withTaskCancellationHandler {
            var frames: [Frame] = []
            var skipped = 0
            for (index, timestamp) in timestamps.enumerated() {
                try Task.checkCancellation()
                do {
                    let (cgImage, _) = try await generator.image(at: CMTime(seconds: timestamp, preferredTimescale: 600))
                    try Task.checkCancellation()
                    guard let data = ImageUtilities.encodeImageData(cgImage: cgImage, format: .jpeg, jpegQuality: 0.95),
                          let thumb = ImageUtilities.resizeCGImage(cgImage, maxSize: CGSize(width: 200, height: 112)) else {
                        throw VideoProcessingError.frameExtractionFailed("Could not encode preview")
                    }
                    let id = UUID()
                    let url = Frame.createTempImageURL(for: id, in: sessionDirectory)
                    try data.write(to: url, options: .atomic)
                    try Task.checkCancellation()
                    let frame = Frame(id: id, timestamp: timestamp, thumbnail: ImageUtilities.nsImage(from: thumb), fullImageURL: url)
                    frames.append(frame)
                    onFrame?(frame)
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    skipped += 1
                }
                progressCallback(Double(index + 1) / Double(timestamps.count), "Extracting frame \(index + 1) of \(timestamps.count)...")
            }
            try Task.checkCancellation()
            guard !frames.isEmpty else { throw VideoProcessingError.noFramesExtracted }
            return ExtractionResult(frames: frames, attemptedCount: timestamps.count, skippedCount: skipped,
                                    backend: .avFoundation, sessionDirectory: sessionDirectory)
        } onCancel: { generator.cancelAllCGImageGeneration() }
    }
    public func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        try Task.checkCancellation()
        guard timestamp.isFinite, timestamp >= 0 else { throw VideoProcessingError.frameExtractionFailed("Invalid timestamp") }
        if cachedVideoURL != videoURL || cachedGenerator == nil {
            let asset = AVURLAsset(url: videoURL)
            cachedAsset = asset; cachedVideoURL = videoURL
            cachedGenerator = AVAssetImageGenerator(asset: asset)
        }
        // Actor methods reenter while decoding. Never share cancellation state between
        // overlapping nudges: the previous task may be cancelling as the next starts.
        let usesCache = !cachedGeneratorInUse
        let generator: AVAssetImageGenerator
        if usesCache, let cached = cachedGenerator {
            generator = cached; cachedGeneratorInUse = true
        } else {
            generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        }
        defer { if usesCache { cachedGeneratorInUse = false } }
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .zero
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await withTaskCancellationHandler {
            do {
                let (image, _) = try await generator.image(at: CMTime(seconds: timestamp, preferredTimescale: 600))
                try Task.checkCancellation()
                return ImageUtilities.nsImage(from: image)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                throw VideoProcessingError.frameExtractionFailed(error.localizedDescription)
            }
        } onCancel: { generator.cancelAllCGImageGeneration() }
    }
}
