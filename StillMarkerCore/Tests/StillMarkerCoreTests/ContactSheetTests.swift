import XCTest
import AppKit
import PDFKit
import ImageIO
@testable import StillMarkerCore

private actor ContactSheetProcessor: VideoProcessing {
    var timestamps: [Double] = []
    let image: NSImage
    init() {
        let bitmap = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(red: 0.3, green: 0.45, blue: 0.55, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        bitmap.setFillColor(CGColor(gray: 0.85, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 540, width: 960, height: 540))
        image = ImageUtilities.nsImage(from: bitmap.makeImage()!)
    }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    func getVideoDuration(videoURL: URL) async throws -> Double { 120 }
    func invalidateCache(for videoURL: URL?) async {}
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL,
        onFrame: (@Sendable (Frame) -> Void)?, progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        fatalError("Contact sheets must request full-resolution frames")
    }
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        timestamps.append(timestamp)
        return image
    }
}

final class ContactSheetTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func frames(_ count: Int) -> [Frame] {
        (0..<count).map { Frame(timestamp: Double($0 * 2), thumbnail: NSImage(size: CGSize(width: 1, height: 1))) }
    }
    func testPDFPageCountsCellsAndExtractableCaptions() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for paper in ContactSheetPaper.allCases {
            for (count, expectedPages, expectedCapacity) in [(7, 1, 16), (20, 2, 16), (41, 2, 30)] {
                let expectedCapacity = paper == .a4 && count <= 20 ? 12 : expectedCapacity
                let processor = ContactSheetProcessor()
                let selected = frames(count)
                let url = folder.appendingPathComponent("sheet.pdf")
                try await ContactSheet.export(videoURL: URL(fileURLWithPath: "/fixture/film.mov"), frames: selected,
                    duration: 120, paper: paper, format: .pdf, to: url, processor: processor,
                    date: Date(timeIntervalSince1970: 1796256000))
                let document = try XCTUnwrap(PDFDocument(url: url))
                XCTAssertEqual(document.pageCount, expectedPages)
                var cellCount = 0
                for index in 0..<document.pageCount {
                    let page = try XCTUnwrap(document.page(at: index))
                    XCTAssertEqual(page.bounds(for: .mediaBox).width, paper.size.width, accuracy: 0.01)
                    let text = try XCTUnwrap(page.string)
                    XCTAssertTrue(text.contains("film.mov"))
                    XCTAssertTrue(text.contains("Duration 02:00.0"))
                    let pageFrames = selected.dropFirst(index * expectedCapacity).prefix(expectedCapacity)
                    for frame in pageFrames { XCTAssertTrue(text.contains(frame.formattedTimestamp), text) }
                    let captions = text.components(separatedBy: .newlines).dropFirst(2).joined(separator: " ").components(separatedBy: .whitespacesAndNewlines).filter { $0.range(of: "^[0-9]+:[0-9]{2}\\.[0-9]$", options: .regularExpression) != nil }
                    XCTAssertEqual(captions.count, pageFrames.count)
                    cellCount += captions.count
                }
                XCTAssertEqual(cellCount, count)
                let calls = await processor.timestamps
                XCTAssertEqual(calls, selected.map(\.timestamp))
            }
        }
    }
    func testPNGDimensionsAndTwentyFrameReviewArtifacts() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for paper in ContactSheetPaper.allCases {
            let url = folder.appendingPathComponent("sheet.png")
            try await ContactSheet.export(videoURL: URL(fileURLWithPath: "/fixture/film.mov"), frames: frames(20),
                duration: 120, paper: paper, format: .png, to: url, processor: ContactSheetProcessor())
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 6000)
            XCTAssertEqual(image.height, paper == .letter ? 5371 : 5303)
            if let path = ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"] {
                let output = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let name = paper == .letter ? "contact-sheet-letter" : "contact-sheet-a4"
                try Data(contentsOf: url).write(to: output.appendingPathComponent(name + ".png"))
                try await ContactSheet.export(videoURL: URL(fileURLWithPath: "/fixture/film.mov"), frames: frames(20),
                    duration: 120, paper: paper, format: .pdf, to: output.appendingPathComponent(name + ".pdf"), processor: ContactSheetProcessor())
                print("Contact sheet fixture: \(name), 20 cells, 2 PDF pages, PNG \(image.width)x\(image.height)")
            }
        }
    }
    func testColumnThresholdsAndPortraitContainment() throws {
        for (count, columns) in [(7, 4), (20, 4), (21, 5), (40, 5), (41, 6)] {
            let layout = try ContactSheet.Layout(count: count, aspect: 9 / 16, paper: .a4)
            XCTAssertEqual(layout.columns, columns)
            for index in 0..<min(count, layout.capacity) {
                let rect = layout.imageRect(index, height: layout.size.height)
                XCTAssertGreaterThanOrEqual(rect.minY - 13, 24)
                XCTAssertLessThanOrEqual(rect.maxX, layout.size.width - 36 + 0.001)
                XCTAssertEqual(rect.width / rect.height, 9 / 16, accuracy: 0.001)
            }
        }
    }
    func testEmptyInvalidAndCancellationDoNotOverwriteDestination() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("keep.pdf")
        let original = Data("keep".utf8)
        try original.write(to: url)
        for (selected, duration) in [(frames(0), 1.0), (frames(1), Double.nan)] {
            do {
                try await ContactSheet.export(videoURL: url, frames: selected, duration: duration, format: .pdf, to: url, processor: ContactSheetProcessor())
                XCTFail("Expected invalid input rejection")
            } catch { XCTAssertTrue(error is ContactSheetError) }
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await ContactSheet.export(videoURL: url, frames: frames(7), duration: 120, format: .pdf, to: url, processor: ContactSheetProcessor())
        }
        do { try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}
