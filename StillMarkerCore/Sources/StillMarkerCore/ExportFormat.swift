import UniformTypeIdentifiers

public enum ExportFormat: String, CaseIterable, Sendable {
    case png = "PNG (default)"
    case jpeg = "JPEG (100% Quality)"
    case tiff = "TIFF"

    public var fileExtension: String {
        switch self { case .png: return "png"; case .jpeg: return "jpg"; case .tiff: return "tiff" }
    }
    public var contentType: UTType {
        switch self { case .png: return .png; case .jpeg: return .jpeg; case .tiff: return .tiff }
    }
}
