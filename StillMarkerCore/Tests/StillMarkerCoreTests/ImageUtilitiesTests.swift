import XCTest
import AppKit
import ImageIO
@testable import StillMarkerCore

final class ImageUtilitiesTests: XCTestCase {
    static func makeImage(width: Int = 640, height: Int = 360, colorSpace: CGColorSpace? = nil) throws -> CGImage {
        let space = try XCTUnwrap(colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
    func testAspectRatioAndInvalidSize() throws {
        let source = try Self.makeImage()
        let small = try XCTUnwrap(ImageUtilities.resizeCGImage(source, maxSize: CGSize(width: 200, height: 200)))
        XCTAssertEqual(small.width, 200)
        XCTAssertEqual(small.height, 112)
        XCTAssertNil(ImageUtilities.resizeCGImage(source, maxSize: .zero))
        XCTAssertNil(ImageUtilities.resizeCGImage(source, maxSize: CGSize(width: CGFloat.nan, height: 100)))
        XCTAssertNil(ImageUtilities.resizeCGImage(source, maxSize: CGSize(width: -1, height: 100)))
    }
    func testGrayColorSpaceFallsBackSafely() throws {
        let gray = try XCTUnwrap(CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let image = try XCTUnwrap(gray.makeImage())
        let resized = try XCTUnwrap(ImageUtilities.resizeCGImage(image, maxSize: CGSize(width: 10, height: 10)))
        XCTAssertEqual(resized.width, 10)
        XCTAssertEqual(resized.height, 5)
        XCTAssertEqual(resized.colorSpace?.model, .rgb)
    }
    func testConcurrentResizing() async throws {
        let source = try Self.makeImage()
        let sizes = await withTaskGroup(of: [Int].self) { group in
            for _ in 0..<20 {
                group.addTask {
                    guard let image = ImageUtilities.resizeCGImage(source, maxSize: CGSize(width: 320, height: 180)) else { return [] }
                    return [image.width, image.height]
                }
            }
            var results: [[Int]] = []
            for await result in group { results.append(result) }
            return results
        }
        XCTAssertEqual(sizes.count, 20)
        XCTAssertTrue(sizes.allSatisfy { $0 == [320, 180] })
    }
    func testEncodingsRoundTripDimensionsAndHeaders() throws {
        let source = try Self.makeImage(width: 1280, height: 720)
        for format in ExportFormat.allCases {
            let data = try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: source, format: format))
            let decodedSource = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decodedSource, 0, nil))
            XCTAssertEqual(decoded.width, 1280)
            XCTAssertEqual(decoded.height, 720)
            switch format {
            case .png: XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
            case .jpeg: XCTAssertEqual(Array(data.prefix(2)), [255, 216])
            case .tiff: XCTAssertTrue([[73, 73, 42, 0], [77, 77, 0, 42]].contains(Array(data.prefix(4))))
            }
            XCTAssertNotNil(ImageUtilities.encodeImageData(nsImage: ImageUtilities.nsImage(from: source), format: format))
        }
    }
    func testDisplayP3ProfileSurvivesLosslessExport() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let source = try Self.makeImage(colorSpace: space)
        for format in [ExportFormat.png, .tiff] {
            let data = try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: source, format: format))
            let input = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let result = try XCTUnwrap(CGImageSourceCreateImageAtIndex(input, 0, nil))
            XCTAssertEqual(result.colorSpace?.name, source.colorSpace?.name)
        }
    }
}
