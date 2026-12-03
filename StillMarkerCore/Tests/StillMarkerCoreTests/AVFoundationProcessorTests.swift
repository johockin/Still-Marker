import XCTest
import AppKit
@testable import StillMarkerCore

private final class RecordedFrames: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double] = []
    func append(_ timestamp: Double) { lock.lock(); storage.append(timestamp); lock.unlock() }
    var timestamps: [Double] { lock.lock(); defer { lock.unlock() }; return storage }
}
final class AVFoundationProcessorTests: XCTestCase {
    func testRealExtractionStreamsInOrder() async throws {
        let factory = try SyntheticVideoFactory()
        let url = try await factory.makeVideo()
        let processor = AVFoundationProcessor()
        let duration = try await processor.getVideoDuration(videoURL: url)
        XCTAssertEqual(duration, 2.5, accuracy: 0.1)
        let recorded = RecordedFrames()
        let result = try await processor.extractFrames(from: url, sessionDirectory: factory.directory, onFrame: { recorded.append($0.timestamp) }, progressCallback: { _, _ in })
        XCTAssertEqual(result.frames.count, 3)
        XCTAssertEqual(result.attemptedCount, 3)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(recorded.timestamps, [0, 1, 2])
        XCTAssertTrue(result.frames.allSatisfy { $0.fullImageURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false })
    }
    func testExplicitDensityIsHonoured() async throws {
        let factory = try SyntheticVideoFactory()
        let url = try await factory.makeVideo(duration: 8)
        let result = try await AVFoundationProcessor().extractFrames(from: url, density: .threeSeconds,
            sessionDirectory: factory.directory, progressCallback: { _, _ in })
        XCTAssertEqual(result.frames.map(\.timestamp), [0, 3, 6])
        XCTAssertEqual(result.attemptedCount, 3)
    }
    func testSourceResolutionAndPortraitTransform() async throws {
        let factory = try SyntheticVideoFactory(), processor = AVFoundationProcessor()
        let hd = try await factory.makeVideo(width: 1280, height: 720)
        let image = try await processor.extractSingleFrame(from: hd, at: 1)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(cg.width, 1280); XCTAssertEqual(cg.height, 720)
        let portrait = try await factory.makeVideo(rotated: true, fileExtension: "mov")
        let rotated = try await processor.extractSingleFrame(from: portrait, at: 1)
        let rotatedCG = try XCTUnwrap(rotated.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(rotatedCG.width, 360); XCTAssertEqual(rotatedCG.height, 640)
    }
    func testCorruptVideoHasTypedError() async throws {
        let factory = try SyntheticVideoFactory()
        do { _ = try await AVFoundationProcessor().getVideoDuration(videoURL: factory.makeCorruptVideo()); XCTFail("Expected failure") }
        catch { XCTAssertTrue(error is VideoProcessingError) }
    }
    func testTruncatedVideoHasTypedError() async throws {
        let factory = try SyntheticVideoFactory()
        let url = try await factory.makeTruncatedVideo()
        do { _ = try await AVFoundationProcessor().getVideoDuration(videoURL: url); XCTFail("Expected failure") }
        catch { XCTAssertTrue(error is VideoProcessingError) }
    }
    func testCancellationAfterFirstStreamedFrame() async throws {
        let factory = try SyntheticVideoFactory()
        let url = try await factory.makeVideo(duration: 8)
        let firstFrame = expectation(description: "First frame")
        let resume = DispatchSemaphore(value: 0)
        let task = Task {
            try await AVFoundationProcessor().extractFrames(from: url, sessionDirectory: factory.directory,
                onFrame: { if $0.timestamp == 0 { firstFrame.fulfill(); _ = resume.wait(timeout: .now() + 10) } }, progressCallback: { _, _ in })
        }
        await fulfillment(of: [firstFrame], timeout: 10)
        task.cancel()
        resume.signal()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
