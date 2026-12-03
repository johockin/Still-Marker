import Foundation
import UniformTypeIdentifiers

public enum SupportedMedia {
    public static let supportedExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "asf",
        "mts", "m2ts", "mxf", "ts", "mpg", "mpeg", "vob", "ogv", "ogg", "3gp", "3g2"
    ]
    public static let cameraRawExtensions: Set<String> = ["r3d", "ari", "braw", "crm", "dng"]
    public static var pickerContentTypes: [UTType] {
        var types: [UTType] = [.movie, .video]
        for ext in supportedExtensions.sorted() {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }
    public static func isSupported(url: URL) -> Bool {
        url.isFileURL && supportedExtensions.contains(url.pathExtension.lowercased())
    }
    public static func unsupportedMessage(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if cameraRawExtensions.contains(ext) {
            return "Camera RAW (.\(ext)) requires the camera maker’s software. Export a ProRes or MP4 video first."
        }
        return "This file type\(ext.isEmpty ? "" : " (.\(ext))") isn’t supported. Choose a video such as MOV, MP4, MKV or MXF."
    }
}
