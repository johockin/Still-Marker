import XCTest
import AppKit
import ImageIO
@testable import StillMarkerCore

private actor ExportMock: VideoProcessing {
    let image: NSImage
    let failAt: Double?
    let pauseAt: Double?
    var calls = 0
    var paused = false
    init(image: NSImage, failAt: Double? = nil, pauseAt: Double? = nil) {
        self.image = image; self.failAt = failAt; self.pauseAt = pauseAt
    }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    func getVideoDuration(videoURL: URL) async throws -> Double { 8 }
    func invalidateCache(for videoURL: URL?) async {}
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL, onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        ExtractionResult(frames: [], attemptedCount: 0, skippedCount: 0, backend: .avFoundation, sessionDirectory: sessionDirectory)
    }
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        calls += 1
        if timestamp == failAt { throw VideoProcessingError.frameExtractionFailed("Fixture failure") }
        if timestamp == pauseAt {
            paused = true
            try await Task.sleep(nanoseconds: 10_000_000_000)
        }
        return image
    }
}

final class FrameExporterTests: XCTestCase {
    func testFilenameSanitizationAndReservations() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let filename = FrameExporter.filename(videoURL: URL(fileURLWithPath: "/tmp/film:take\\one.mov"), timestamp: 65.2)
        XCTAssertEqual(filename, "film_take_one_frame_01-05-2")
        XCTAssertEqual(FrameExporter.filename(videoURL: nil, timestamp: 0), "frame_00-00-0")
        var reserved: Set<String> = []
        let first = FrameExporter.uniqueDestinationURL(in: folder, baseName: "frame", fileExtension: "png", reserved: &reserved)
        let second = FrameExporter.uniqueDestinationURL(in: folder, baseName: "frame", fileExtension: "png", reserved: &reserved)
        XCTAssertEqual(first.lastPathComponent, "frame.png")
        XCTAssertEqual(second.lastPathComponent, "frame_2.png")
        try Data().write(to: folder.appendingPathComponent("frame_3.png"))
        XCTAssertEqual(FrameExporter.uniqueDestinationURL(in: folder, baseName: "frame", fileExtension: "png", reserved: &reserved).lastPathComponent, "frame_4.png")
    }
    func testSingleExportsHaveFullSourceDimensions() async throws {
        let factory = try SyntheticVideoFactory()
        let source = try await factory.makeVideo(width: 1280, height: 720)
        let processor = AVFoundationProcessor()
        for format in ExportFormat.allCases {
            let output = factory.directory.appendingPathComponent("export.\(format.fileExtension)")
            try await FrameExporter.exportSingle(videoURL: source, timestamp: 1, format: format, to: output, processor: processor)
            let data = try Data(contentsOf: output)
            let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
            XCTAssertEqual(image.width, 1280)
            XCTAssertEqual(image.height, 720)
        }
    }
    func testBatchCollisionAndPartialFailures() async throws {
        let factory = try SyntheticVideoFactory()
        let image = ImageUtilities.nsImage(from: try ImageUtilitiesTests.makeImage())
        let processor = ExportMock(image: image, failAt: 2)
        let frames = [1.01, 1.02, 2].map { Frame(timestamp: $0, image: image) }
        let result = await FrameExporter.exportBatch(videoURL: factory.directory.appendingPathComponent("film.mov"), frames: frames,
            format: .png, to: factory.directory, processor: processor)
        XCTAssertEqual(result.succeeded, 2)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.cancelled, 0)
        XCTAssertEqual(result.failureMessages.count, 1)
        XCTAssertEqual(Set(result.outputURLs).count, 2)
        XCTAssertTrue(result.outputURLs[1].lastPathComponent.hasSuffix("_2.png"))
        XCTAssertTrue(result.outputURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
    func testMidBatchCancellationAccountsForRemainingFrames() async throws {
        let factory = try SyntheticVideoFactory()
        let image = ImageUtilities.nsImage(from: try ImageUtilitiesTests.makeImage())
        let processor = ExportMock(image: image, pauseAt: 1)
        let frames = [0.0, 1, 2].map { Frame(timestamp: $0, image: image) }
        let task = Task {
            await FrameExporter.exportBatch(videoURL: factory.directory.appendingPathComponent("film.mov"), frames: frames,
                format: .png, to: factory.directory, processor: processor)
        }
        let deadline = Date().addingTimeInterval(5)
        while !(await processor.paused), Date() < deadline { await Task.yield() }
        let paused = await processor.paused
        XCTAssertTrue(paused)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.succeeded, 1)
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(result.cancelled, 2)
        XCTAssertEqual(result.succeeded + result.failed + result.cancelled, frames.count)
    }
}


extension FrameExporterTests {
    func testSingleAndBatchProvenanceInEveryFormat() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = ImageUtilities.nsImage(from: try ImageUtilitiesTests.makeImage())
        let processor = ExportMock(image: image)
        let video = URL(fileURLWithPath: "/private/source/film.mov")
        for format in ExportFormat.allCases {
            let single = folder.appendingPathComponent("single.\(format.fileExtension)")
            try await FrameExporter.exportSingle(videoURL: video, timestamp: 65.125, format: format, to: single, processor: processor)
            try StillProvenanceTests.assertProvenance(Data(contentsOf: single), filename: "film.mov", seconds: 65.125, timecode: "00:01:05.125")
            let frames = [65.125, 3723.456].map { Frame(timestamp: $0, image: image) }
            let result = await FrameExporter.exportBatch(videoURL: video, frames: frames, format: format, to: folder, processor: processor)
            XCTAssertEqual(result.succeeded, 2)
            XCTAssertEqual(result.failed, 0)
            for (index, output) in result.outputURLs.enumerated() {
                try StillProvenanceTests.assertProvenance(Data(contentsOf: output), filename: "film.mov", seconds: frames[index].timestamp,
                    timecode: index == 0 ? "00:01:05.125" : "01:02:03.456")
            }
        }
    }
    func testInvalidTimestampDoesNotExtractOrWrite() async throws {
        let processor = ExportMock(image: ImageUtilities.nsImage(from: try ImageUtilitiesTests.makeImage()))
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        do {
            try await FrameExporter.exportSingle(videoURL: URL(fileURLWithPath: "/source.mov"), timestamp: .nan,
                format: .png, to: destination, processor: processor)
            XCTFail("Expected invalid timestamp error")
        } catch { XCTAssertTrue(error is VideoProcessingError) }
        let calls = await processor.calls
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
