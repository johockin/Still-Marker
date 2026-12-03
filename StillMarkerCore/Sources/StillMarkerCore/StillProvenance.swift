import Foundation
import ImageIO

/// Source identity for an exported frame. ImageDescription is the TIFF/EXIF
/// IFD0 field; UserComment is in the EXIF IFD. XMP also retains exact seconds.
/// ImageIO maps ImageDescription to dc:description (and format-specific fields).
/// Legacy ASCII fields may transliterate Unicode; dc:source retains it exactly.
public struct StillProvenance: Sendable, Equatable {
    public static let namespace = "https://stillmarker.app/ns/1.0/"
    public let sourceFilename: String
    public let seconds: Double
    public let timecode: String

    public init?(sourceURL: URL, seconds: Double) {
        // Bound conversion before rounding so malformed timestamps cannot trap.
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int64.max / 1000) else { return nil }
        self.sourceFilename = sourceURL.lastPathComponent
        self.seconds = seconds
        let milliseconds = Int64((seconds * 1000).rounded())
        self.timecode = String(format: "%02lld:%02lld:%02lld.%03lld",
            milliseconds / 3_600_000, milliseconds / 60_000 % 60,
            milliseconds / 1000 % 60, milliseconds % 1000)
    }

    public var imageDescription: String { "\(sourceFilename) @ \(timecode) (\(seconds) seconds)" }

    func imageMetadata() -> CGImageMetadata? {
        let metadata = CGImageMetadataCreateMutable()
        guard CGImageMetadataRegisterNamespaceForPrefix(metadata, Self.namespace as CFString, "stillmarker" as CFString, nil),
              CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary,
                  kCGImagePropertyTIFFImageDescription, imageDescription as CFString),
              CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyExifDictionary,
                  kCGImagePropertyExifUserComment, imageDescription as CFString),
              CGImageMetadataSetValueWithPath(metadata, nil, "dc:source" as CFString, sourceFilename as CFString),
              CGImageMetadataSetValueWithPath(metadata, nil, "stillmarker:timecode" as CFString, timecode as CFString),
              CGImageMetadataSetValueWithPath(metadata, nil, "stillmarker:seconds" as CFString, String(seconds) as CFString)
        else { return nil }
        return metadata
    }
}
