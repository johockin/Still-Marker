import AppKit
import XCTest
@testable import StillMarkerCore

private actor BackendProbe: VideoProcessing {
    enum Behavior { case success, cancelled, failure, cancelThenFail }
    let behavior: Behavior
    private(set) var calls = 0
    private(set) var invalidations = 0
    private(set) var densities: [ExtractionDensity] = []
    init(_ behavior: Behavior) { self.behavior = behavior }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    private func check() throws {
        calls += 1
        switch behavior {
        case .success: break
        case .cancelled: throw CancellationError()
        case .failure: throw VideoProcessingError.noFramesExtracted
        case .cancelThenFail:
            withUnsafeCurrentTask { $0?.cancel() }
            throw VideoProcessingError.noFramesExtracted
        }
    }
    func getVideoDuration(videoURL: URL) async throws -> Double { try check(); return 2.5 }
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL, onFrame: (@Sendable (Frame) -> Void)?, progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        densities.append(density)
        try check()
        return ExtractionResult(frames: [], attemptedCount: 0, skippedCount: 0, backend: .avFoundation, sessionDirectory: sessionDirectory)
    }
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        try check(); return NSImage(size: CGSize(width: 1, height: 1))
    }
    func invalidateCache(for videoURL: URL?) async { invalidations += 1 }
}
private actor DeferredBackendProbe: VideoProcessing {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var calls = 0
    let started: @Sendable () -> Void
    init(started: @escaping @Sendable () -> Void) { self.started = started }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    func getVideoDuration(videoURL: URL) async throws -> Double {
        calls += 1
        if calls == 1 {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                started()
            }
        }
        throw VideoProcessingError.noFramesExtracted
    }
    func release() { continuation?.resume(); continuation = nil }
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL, onFrame: (@Sendable (Frame) -> Void)?, progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        throw VideoProcessingError.noFramesExtracted
    }
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage { throw VideoProcessingError.noFramesExtracted }
    func invalidateCache(for videoURL: URL?) async {}
}
final class VideoProcessorTests: XCTestCase {
    func testDensityReachesNativeAndFallbackIncludingCachedRoute() async throws {
        let native = BackendProbe(.failure), fallback = BackendProbe(.success)
        let processor = VideoProcessor(native: native, fallback: fallback)
        let url = URL(fileURLWithPath: "/fixture.mov")
        for density in [ExtractionDensity.threeSeconds, .tenSeconds] {
            _ = try await processor.extractFrames(from: url, density: density,
                sessionDirectory: url.deletingLastPathComponent(), progressCallback: { _, _ in })
        }
        let nativeDensities = await native.densities
        let fallbackDensities = await fallback.densities
        XCTAssertEqual(nativeDensities, [.threeSeconds])
        XCTAssertEqual(fallbackDensities, [.threeSeconds, .tenSeconds])
    }
    func testCancellationNeverFallsBackForAnyOperation() async throws {
        let url = URL(fileURLWithPath: "/fixture.mov")
        for behavior in [BackendProbe.Behavior.cancelled, .cancelThenFail] {
            for operation in 0..<3 {
                let native = BackendProbe(behavior), fallback = BackendProbe(.success)
                let processor = VideoProcessor(native: native, fallback: fallback)
                let task = Task {
                    switch operation {
                    case 0: _ = try await processor.getVideoDuration(videoURL: url)
                    case 1: _ = try await processor.extractFrames(from: url, sessionDirectory: url.deletingLastPathComponent(), progressCallback: { _, _ in })
                    default: _ = try await processor.extractSingleFrame(from: url, at: 0)
                    }
                }
                do { try await task.value; XCTFail("Expected cancellation") }
                catch { XCTAssertTrue(error is CancellationError) }
                let calls = await fallback.calls
                XCTAssertEqual(calls, 0)
            }
        }
    }
    func testInvalidationReprobesNativeBackend() async throws {
        let url = URL(fileURLWithPath: "/fixture.mov")
        let native = BackendProbe(.failure), fallback = BackendProbe(.success)
        let processor = VideoProcessor(native: native, fallback: fallback)
        _ = try await processor.getVideoDuration(videoURL: url)
        _ = try await processor.getVideoDuration(videoURL: url)
        let initial = await native.calls
        XCTAssertEqual(initial, 1)
        await processor.invalidateCache(for: url)
        _ = try await processor.getVideoDuration(videoURL: url)
        let reprobed = await native.calls
        let invalidations = await native.invalidations
        XCTAssertEqual(reprobed, 2)
        XCTAssertEqual(invalidations, 1)
    }
    func testInvalidationDuringProbeCannotRepopulateOldCache() async throws {
        let started = expectation(description: "Probe suspended")
        let native = DeferredBackendProbe(started: { started.fulfill() })
        let processor = VideoProcessor(native: native, fallback: BackendProbe(.success))
        let url = URL(fileURLWithPath: "/fixture.mov")
        let task = Task { try await processor.getVideoDuration(videoURL: url) }
        await fulfillment(of: [started], timeout: 2)
        await processor.invalidateCache(for: url)
        await native.release()
        _ = try await task.value
        _ = try await processor.getVideoDuration(videoURL: url)
        let calls = await native.calls
        XCTAssertEqual(calls, 2, "An obsolete in-flight probe must not undo invalidation")
    }

}
