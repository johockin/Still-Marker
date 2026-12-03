import AppKit
import Foundation

/// Images are immutable after publication; cache mutation affects only this value's copy.
public struct Frame: Identifiable, Hashable, @unchecked Sendable {
    public let id: UUID
    public let timestamp: Double
    public let thumbnail: NSImage
    public let fullImageURL: URL?
    private var cachedFullImage: NSImage?
    public var formattedTimestamp: String { Self.formatTimestamp(timestamp) }
    public var image: NSImage {
        cachedFullImage ?? fullImageURL.flatMap { NSImage(contentsOf: $0) } ?? thumbnail
    }
    public init(id: UUID = UUID(), timestamp: Double, thumbnail: NSImage, fullImageURL: URL? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.thumbnail = thumbnail
        self.fullImageURL = fullImageURL
    }
    public init(id: UUID = UUID(), timestamp: Double, image: NSImage) {
        self.init(id: id, timestamp: timestamp, thumbnail: image.resizedToFit(maxSize: CGSize(width: 200, height: 112)))
        cachedFullImage = image
    }
    public mutating func loadFullImageIntoCache() {
        if cachedFullImage == nil { cachedFullImage = fullImageURL.flatMap { NSImage(contentsOf: $0) } }
    }
    public mutating func clearFullImageCache() { cachedFullImage = nil }
    public static func formatTimestamp(_ timestamp: Double) -> String {
        guard timestamp.isFinite, timestamp >= 0, timestamp < Double(Int.max / 100) else { return "00:00.0" }
        let rounded = (timestamp * 10).rounded() / 10
        return String(format: "%02d:%04.1f", Int(rounded / 60), rounded.truncatingRemainder(dividingBy: 60))
    }
    public static func formatTimestampForFilename(_ timestamp: Double) -> String {
        formatTimestamp(timestamp).replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
    }
    public static func createTempImageURL(for frameID: UUID, in sessionDirectory: URL) -> URL {
        TempFrameStore.shared.frameFileURL(in: sessionDirectory, frameID: frameID)
    }
    public static func == (lhs: Frame, rhs: Frame) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
