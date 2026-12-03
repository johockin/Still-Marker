import XCTest
@testable import StillMarkerCore

final class SupportedMediaTests: XCTestCase {
    func testSupportedExtensionsAndCase() {
        for ext in ["mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "asf", "mts", "m2ts",
                    "mxf", "ts", "mpg", "mpeg", "vob", "ogv", "ogg", "3gp", "3g2"] {
            XCTAssertTrue(SupportedMedia.isSupported(url: URL(fileURLWithPath: "/tmp/video.\(ext.uppercased())")))
        }
        XCTAssertFalse(SupportedMedia.pickerContentTypes.isEmpty)
        XCTAssertFalse(SupportedMedia.isSupported(url: URL(fileURLWithPath: "/tmp/file.txt")))
    }
    func testMessages() {
        for ext in SupportedMedia.cameraRawExtensions {
            XCTAssertTrue(SupportedMedia.unsupportedMessage(for: URL(fileURLWithPath: "/tmp/camera.\(ext)")).contains("Camera RAW"))
        }
        XCTAssertTrue(SupportedMedia.unsupportedMessage(for: URL(fileURLWithPath: "/tmp/doc.pdf")).contains(".pdf"))
        XCTAssertFalse(SupportedMedia.unsupportedMessage(for: URL(fileURLWithPath: "/tmp/file")).contains("(.)"))
    }
}
