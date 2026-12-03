import AppKit
import Foundation

public enum VideoBackend: String, Sendable, Equatable { case avFoundation, ffmpeg }
public struct ExtractionResult: Sendable {
    public let frames: [Frame]
    public let attemptedCount: Int
    public let skippedCount: Int
    public let backend: VideoBackend
    public let sessionDirectory: URL?
    public init(frames: [Frame], attemptedCount: Int, skippedCount: Int, backend: VideoBackend, sessionDirectory: URL?) {
        self.frames = frames; self.attemptedCount = attemptedCount; self.skippedCount = skippedCount
        self.backend = backend; self.sessionDirectory = sessionDirectory
    }
}
public enum VideoProcessingError: Error, LocalizedError, Equatable {
    case invalidDuration(String), noFramesExtracted, unsupportedFormat(String), ffmpegNotFound
    case ffmpegTimedOut(String), frameExtractionFailed(String)
    public var errorDescription: String? {
        switch self {
        case .invalidDuration(let detail): return "Could not determine video duration. \(detail)"
        case .noFramesExtracted: return "No frames could be extracted from this video."
        case .unsupportedFormat(let detail): return detail
        case .ffmpegNotFound: return "A compatible FFmpeg installation could not be found."
        case .ffmpegTimedOut(let detail): return "FFmpeg timed out. \(detail)"
        case .frameExtractionFailed(let detail): return "Could not extract the frame. \(detail)"
        }
    }
}
public protocol VideoProcessing: Sendable {
    func adaptiveInterval(forDuration duration: Double) -> Double
    func getVideoDuration(videoURL: URL) async throws -> Double
    func extractFrames(from videoURL: URL, offset: Double, sessionDirectory: URL,
                       onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult
    func extractFrames(from videoURL: URL, offset: Double, sessionDirectory: URL,
                       density: ExtractionDensity, onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage
    func invalidateCache(for videoURL: URL?) async
}

public extension VideoProcessing {
    func extractFrames(from videoURL: URL, offset: Double, sessionDirectory: URL,
                       density: ExtractionDensity, onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        guard density == .auto else {
            throw VideoProcessingError.frameExtractionFailed("This processor does not support manual density")
        }
        return try await extractFrames(from: videoURL, offset: offset, sessionDirectory: sessionDirectory,
                                       onFrame: onFrame, progressCallback: progressCallback)
    }
}
