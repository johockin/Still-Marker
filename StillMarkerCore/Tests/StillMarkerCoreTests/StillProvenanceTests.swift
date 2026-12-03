import XCTest
import AppKit
import ImageIO
@testable import StillMarkerCore

final class StillProvenanceTests: XCTestCase {
    func testTimecodeRoundingAndInvalidTimestamps() throws {
        let url = URL(fileURLWithPath: "/private/source/film.mov")
        for (seconds, expected) in [(0.0, "00:00:00.000"), (59.9996, "00:01:00.000"),
                                    (3599.9996, "01:00:00.000"), (360000.125, "100:00:00.125")] {
            XCTAssertEqual(StillProvenance(sourceURL: url, seconds: seconds)?.timecode, expected)
        }
        for seconds in [Double.nan, .infinity, -.infinity, -1, Double.greatestFiniteMagnitude] {
            XCTAssertNil(StillProvenance(sourceURL: url, seconds: seconds))
        }
    }

    static func assertProvenance(_ data: Data, filename: String, seconds: Double,
                                 timecode: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), file: file, line: line)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any], file: file, line: line)
        let description = "\(filename) @ \(timecode) (\(seconds) seconds)"
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        // ImageIO exposes the description in the TIFF dictionary for TIFF,
        // the PNG dictionary for PNG, and as mapped XMP for JPEG.
        let type = CGImageSourceGetType(source) as String?
        if type == "public.tiff" {
            XCTAssertEqual(tiff?[kCGImagePropertyTIFFImageDescription as String] as? String, description, file: file, line: line)
        } else if type == "public.png" {
            let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any]
            XCTAssertEqual(png?[kCGImagePropertyPNGDescription as String] as? String, description, file: file, line: line)
        }
        XCTAssertEqual(exif?[kCGImagePropertyExifUserComment as String] as? String, description, file: file, line: line)
        let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil), file: file, line: line)
        XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, "dc:description" as CFString) as String?, description, file: file, line: line)
        for (path, value) in [("dc:source", filename), ("stillmarker:timecode", timecode),
                               ("stillmarker:seconds", String(seconds))] {
            XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, path as CFString) as String?, value, file: file, line: line)
        }
        let tag = try XCTUnwrap(CGImageMetadataCopyTagWithPath(metadata, nil, "stillmarker:timecode" as CFString))
        XCTAssertEqual(CGImageMetadataTagCopyNamespace(tag) as String?, StillProvenance.namespace)
    }

    func testUnicodeSourceFilenameSurvivesXMP() throws {
        let filename = "Café 🎬 & take <2>.mov"
        let provenance = try XCTUnwrap(StillProvenance(sourceURL: URL(fileURLWithPath: "/private/\(filename)"), seconds: 65.125))
        let image = try ImageUtilitiesTests.makeImage(width: 16, height: 16)
        for format in ExportFormat.allCases {
            let data = try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: image, format: format, provenance: provenance))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
            XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, "dc:source" as CFString) as String?, filename)
            XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, "dc:description" as CFString) as String?, provenance.imageDescription)
        }
    }

    func testMetadataRoundTripPreservesPixelsAndProfilesInEveryFormat() throws {
        let filename = "Camera & take <2>.mov"
        let provenance = try XCTUnwrap(StillProvenance(sourceURL: URL(fileURLWithPath: "/private/source/\(filename)"), seconds: 3723.456789))
        for profile in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709] {
            let image = try ImageUtilitiesTests.makeImage(width: 32, height: 16, colorSpace: XCTUnwrap(CGColorSpace(name: profile)))
            for format in ExportFormat.allCases {
                let baseline = try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: image, format: format, jpegQuality: 0.87))
                let tagged = try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: image, format: format, jpegQuality: 0.87, provenance: provenance))
                try Self.assertProvenance(tagged, filename: filename, seconds: 3723.456789, timecode: "01:02:03.457")
                let plainSource = try XCTUnwrap(CGImageSourceCreateWithData(baseline as CFData, nil))
                let taggedSource = try XCTUnwrap(CGImageSourceCreateWithData(tagged as CFData, nil))
                let plainImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(plainSource, 0, nil))
                let taggedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(taggedSource, 0, nil))
                XCTAssertEqual(taggedImage.width, plainImage.width)
                XCTAssertEqual(taggedImage.height, plainImage.height)
                XCTAssertEqual(taggedImage.colorSpace?.name, plainImage.colorSpace?.name)
                let plainProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(plainSource, 0, nil) as? [String: Any])
                let taggedProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(taggedSource, 0, nil) as? [String: Any])
                let profileName = try XCTUnwrap(plainProperties[kCGImagePropertyProfileName as String] as? String)
                XCTAssertEqual(taggedProperties[kCGImagePropertyProfileName as String] as? String, profileName)
                let plainPixels = try XCTUnwrap(plainImage.dataProvider?.data) as Data
                let taggedPixels = try XCTUnwrap(taggedImage.dataProvider?.data) as Data
                XCTAssertEqual(taggedPixels, plainPixels, "\(format): metadata must not change decoded pixels")
                print("Provenance \(format.rawValue) / \(profileName): fields, profile and pixels verified")
            }
        }
    }
}
