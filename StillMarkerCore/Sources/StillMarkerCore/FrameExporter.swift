import Foundation

public struct BatchExportResult: Sendable, Equatable {
    public let succeeded: Int
    public let failed: Int
    /// Frames not written because the operation was cancelled (including the interrupted frame).
    public let cancelled: Int
    public let outputURLs: [URL]
    public let failureMessages: [String]

    public init(succeeded: Int, failed: Int, cancelled: Int, outputURLs: [URL], failureMessages: [String]) {
        self.succeeded = succeeded
        self.failed = failed
        self.cancelled = cancelled
        self.outputURLs = outputURLs
        self.failureMessages = failureMessages
    }
}

/// Encoded representations for public.tiff and public.png pasteboard types.
/// No pasteboard access occurs in the core.
public struct FramePasteboardData: Sendable {
    public let tiff: Data
    public let png: Data
}

public enum FrameExporter {
    /// Re-extract once from the source, never from the reduced preview cache.
    public static func pasteboardData(videoURL: URL, timestamp: Double,
                                       processor: any VideoProcessing) async throws -> FramePasteboardData {
        try Task.checkCancellation()
        guard let provenance = StillProvenance(sourceURL: videoURL, seconds: timestamp) else {
            throw VideoProcessingError.frameExtractionFailed("Invalid source timestamp.")
        }
        let image = try await processor.extractSingleFrame(from: videoURL, at: timestamp)
        try Task.checkCancellation()
        guard let tiff = ImageUtilities.encodeImageData(nsImage: image, format: .tiff, provenance: provenance),
              let png = ImageUtilities.encodeImageData(nsImage: image, format: .png, provenance: provenance) else {
            throw VideoProcessingError.frameExtractionFailed("Could not encode the source frame for copying.")
        }
        try Task.checkCancellation()
        return FramePasteboardData(tiff: tiff, png: png)
    }

    public static func filename(videoURL: URL?, timestamp: Double) -> String {
        let prefix = videoURL.map { sanitize($0.deletingPathExtension().lastPathComponent) + "_" } ?? ""
        return "\(prefix)frame_\(Frame.formatTimestampForFilename(timestamp))"
    }
    private static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "frame" : cleaned
    }
    public static func uniqueDestinationURL(in folderURL: URL, baseName: String, fileExtension: String,
                                             reserved: inout Set<String>) -> URL {
        let name = sanitize(baseName)
        let ext = sanitize(fileExtension)
        var suffix = 1
        while true {
            let candidate = "\(name)\(suffix == 1 ? "" : "_\(suffix)").\(ext)"
            let url = folderURL.appendingPathComponent(candidate)
            // Reserve case-insensitively too, for the default macOS filesystem.
            if !reserved.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }),
               !FileManager.default.fileExists(atPath: url.path) {
                reserved.insert(candidate)
                return url
            }
            suffix += 1
        }
    }
    public static func exportSingle(videoURL: URL, timestamp: Double, format: ExportFormat,
                                     to destinationURL: URL, processor: any VideoProcessing) async throws {
        try Task.checkCancellation()
        guard let provenance = StillProvenance(sourceURL: videoURL, seconds: timestamp) else {
            throw VideoProcessingError.frameExtractionFailed("Invalid source timestamp.")
        }
        let image = try await processor.extractSingleFrame(from: videoURL, at: timestamp)
        try Task.checkCancellation()
        guard let data = ImageUtilities.encodeImageData(nsImage: image, format: format, provenance: provenance) else {
            throw VideoProcessingError.frameExtractionFailed("Could not encode the source frame as \(format.rawValue).")
        }
        try Task.checkCancellation()
        try data.write(to: destinationURL, options: .atomic)
    }
    public static func exportBatch(videoURL: URL, frames: [Frame], format: ExportFormat,
                                   to folderURL: URL, processor: any VideoProcessing,
                                   onProgress: (@Sendable (Int, Int) -> Void)? = nil) async -> BatchExportResult {
        var outputs: [URL] = []
        var failures: [String] = []
        var reserved: Set<String> = []
        var cancelled = 0
        for (index, frame) in frames.enumerated() {
            if Task.isCancelled { cancelled = frames.count - index; break }
            let destination = uniqueDestinationURL(in: folderURL,
                baseName: filename(videoURL: videoURL, timestamp: frame.timestamp),
                fileExtension: format.fileExtension, reserved: &reserved)
            do {
                try await exportSingle(videoURL: videoURL, timestamp: frame.timestamp, format: format,
                                       to: destination, processor: processor)
                outputs.append(destination)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    cancelled = frames.count - index
                    break
                }
                failures.append("\(frame.formattedTimestamp): \(error.localizedDescription)")
            }
            onProgress?(index + 1, frames.count)
        }
        return BatchExportResult(succeeded: outputs.count, failed: failures.count, cancelled: cancelled,
                                 outputURLs: outputs, failureMessages: failures)
    }
}
