import AppKit
import Foundation

public actor VideoProcessor: VideoProcessing {
    public static let shared = VideoProcessor()
    private let native: any VideoProcessing
    private let fallback: any VideoProcessing
    private var backendForURL: [URL: VideoBackend] = [:]
    private var cacheEpoch: UInt64 = 0
    public init(native: any VideoProcessing = AVFoundationProcessor(), fallback: any VideoProcessing = FFmpegProcessor()) {
        self.native = native; self.fallback = fallback
    }
    private func remember(_ backend: VideoBackend, for url: URL, epoch: UInt64) {
        guard epoch == cacheEpoch else { return }
        backendForURL[url] = backend
    }
    public nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { FrameSchedule.adaptiveInterval(forDuration: duration) }
    public func invalidateCache(for videoURL: URL? = nil) async {
        cacheEpoch &+= 1
        if let videoURL { backendForURL.removeValue(forKey: videoURL) } else { backendForURL.removeAll() }
        await native.invalidateCache(for: videoURL)
        await fallback.invalidateCache(for: videoURL)
    }
    public func getVideoDuration(videoURL: URL) async throws -> Double {
        try Task.checkCancellation()
        let epoch = cacheEpoch
        if backendForURL[videoURL] == .ffmpeg { return try await fallback.getVideoDuration(videoURL: videoURL) }
        do {
            let duration = try await native.getVideoDuration(videoURL: videoURL)
            try Task.checkCancellation(); remember(.avFoundation, for: videoURL, epoch: epoch); return duration
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let duration = try await fallback.getVideoDuration(videoURL: videoURL)
            try Task.checkCancellation(); remember(.ffmpeg, for: videoURL, epoch: epoch); return duration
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
        try Task.checkCancellation()
        let epoch = cacheEpoch
        if backendForURL[videoURL] == .ffmpeg {
            return try await fallback.extractFrames(from: videoURL, offset: offset, sessionDirectory: sessionDirectory, density: density, onFrame: onFrame, progressCallback: progressCallback)
        }
        do {
            let result = try await native.extractFrames(from: videoURL, offset: offset, sessionDirectory: sessionDirectory, density: density, onFrame: onFrame, progressCallback: progressCallback)
            try Task.checkCancellation(); remember(.avFoundation, for: videoURL, epoch: epoch); return result
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let result = try await fallback.extractFrames(from: videoURL, offset: offset, sessionDirectory: sessionDirectory, density: density, onFrame: onFrame, progressCallback: progressCallback)
            try Task.checkCancellation(); remember(.ffmpeg, for: videoURL, epoch: epoch); return result
        }
    }
    public func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        try Task.checkCancellation()
        let epoch = cacheEpoch
        if backendForURL[videoURL] == .ffmpeg { return try await fallback.extractSingleFrame(from: videoURL, at: timestamp) }
        do {
            let image = try await native.extractSingleFrame(from: videoURL, at: timestamp)
            try Task.checkCancellation(); remember(.avFoundation, for: videoURL, epoch: epoch); return image
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let image = try await fallback.extractSingleFrame(from: videoURL, at: timestamp)
            try Task.checkCancellation(); remember(.ffmpeg, for: videoURL, epoch: epoch); return image
        }
    }
}
