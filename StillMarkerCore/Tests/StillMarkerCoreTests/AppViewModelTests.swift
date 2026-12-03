import AppKit
import XCTest
@testable import StillMarkerCore

private actor ControlledProcessor: VideoProcessing {
    struct Request: Sendable {
        let onFrame: (@Sendable (Frame) -> Void)?
        let progress: @Sendable (Double, String) -> Void
        let continuation: CheckedContinuation<ExtractionResult, Error>
        let directory: URL
    }
    private var requests: [URL: Request] = [:]
    private var duration: Double = 8
    private(set) var lastDensity: ExtractionDensity?
    func setDuration(_ value: Double) { duration = value }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    func getVideoDuration(videoURL: URL) async throws -> Double { duration }
    func invalidateCache(for videoURL: URL?) async {}
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        NSImage(size: NSSize(width: 1, height: 1))
    }
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL,
                       onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        lastDensity = density
        return try await withCheckedThrowingContinuation { continuation in
            requests[videoURL] = Request(onFrame: onFrame, progress: progressCallback,
                                        continuation: continuation, directory: sessionDirectory)
        }
    }
    func hasRequest(_ url: URL) -> Bool { requests[url] != nil }
    func stream(_ frame: Frame, for url: URL) {
        requests[url]?.onFrame?(frame)
        requests[url]?.progress(0.5, "Streaming")
    }
    func finish(_ url: URL, frames: [Frame], skipped: Int = 0) {
        guard let request = requests.removeValue(forKey: url) else { return }
        request.continuation.resume(returning: ExtractionResult(frames: frames, attemptedCount: frames.count + skipped,
            skippedCount: skipped, backend: .avFoundation, sessionDirectory: request.directory))
    }
    func fail(_ url: URL, error: Error = VideoProcessingError.frameExtractionFailed("Late failure")) {
        requests.removeValue(forKey: url)?.continuation.resume(throwing: error)
    }
}

@MainActor
final class AppViewModelTests: XCTestCase {
    private func frame(_ timestamp: Double) -> Frame {
        Frame(timestamp: timestamp, thumbnail: NSImage(size: NSSize(width: 1, height: 1)))
    }
    private func fixture() throws -> (URL, ControlledProcessor, SessionStore, AppViewModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let processor = ControlledProcessor()
        let store = SessionStore(fileURL: root.appendingPathComponent("session.json"))
        return (root, processor, store, AppViewModel(processor: processor, sessionStore: store, tempStore: TempFrameStore(baseDirectory: root)))
    }
    private func waitForRequest(_ url: URL, processor: ControlledProcessor) async throws {
        for _ in 0..<1000 {
            if await processor.hasRequest(url) { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Processor never received request")
    }
    private func settle(until condition: @MainActor () -> Bool) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("State did not settle")
    }
    func testStaleBookmarkRepickKeepsPicksAndRefreshesBookmark() async throws {
        let (root, processor, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("saved.mov")
        let saved = PersistedSession(videoPath: url.path, videoBookmark: Data([0]),
            pickTimestamps: [1.25], pickSourceIndices: [1], lastViewMode: "preview",
            lastFrameIndex: 1, selectedExportFormat: "TIFF")
        store.save(saved)
        model.restoreSession(resolve: { _ in nil }) // Resolved but stale under the new identity.
        XCTAssertEqual(model.state, .upload)
        XCTAssertEqual(model.pendingRestore, saved)
        XCTAssertTrue(model.bannerMessage?.contains("Choose saved.mov again") == true)
        XCTAssertEqual(store.load(), saved)
        model.restoreSession(resolve: { _ in throw CocoaError(.fileReadNoPermission) })
        XCTAssertEqual(store.load(), saved)
        model.startProcessing(videoURL: url, isSecurityScoped: true)
        XCTAssertEqual(model.pendingRestore, saved)
        try await waitForRequest(url, processor: processor)
        await processor.finish(url, frames: [frame(0), frame(1)])
        try await settle { model.isExtractionComplete }
        let restored = try XCTUnwrap(model.consumePendingRestore())
        XCTAssertEqual(restored.pickTimestamps, [1.25])
        XCTAssertEqual(restored.lastFrameIndex, 1)
        XCTAssertEqual(restored.selectedExportFormat, "TIFF")
        XCTAssertEqual(SessionStore.matchRestoredPicks(saved: restored, in: model.extractedFrames).frames.first?.timestamp, 1.25)
    }

    func testStreamingCompletionAndSkippedCount() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        let first = frame(0)
        model.startProcessing(videoURL: url)
        XCTAssertEqual(model.state, .processing)
        try await waitForRequest(url, processor: processor)
        await processor.stream(first, for: url)
        try await settle { model.extractedFrames.count == 1 && model.processingProgress == 0.5 }
        XCTAssertEqual(model.processingProgress, 0.5)
        await processor.finish(url, frames: [first, frame(1)], skipped: 2)
        try await settle { model.isExtractionComplete }
        XCTAssertEqual(model.extractedFrames.count, 2)
        XCTAssertEqual(model.skippedFrameCount, 2)
        XCTAssertEqual(model.lastBackendUsed, .avFoundation)
        XCTAssertEqual(model.videoDuration, 8)
        XCTAssertEqual(model.state, .processing)
        XCTAssertFalse(model.theater.shouldSettleIntoGrid)
        model.advanceTheater()
        XCTAssertEqual(model.state, .results)
        XCTAssertTrue(model.theater.shouldSettleIntoGrid)
    }
    func testSupersededFramesAndErrorsCannotCorruptNewVideo() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.mov"), b = root.appendingPathComponent("b.mov")
        model.startProcessing(videoURL: a)
        try await waitForRequest(a, processor: processor)
        let oldDirectory = try XCTUnwrap(model.activeSessionDirectory)
        model.startProcessing(videoURL: b)
        try await waitForRequest(b, processor: processor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldDirectory.path))
        await processor.stream(frame(99), for: a)
        await processor.fail(a)
        let newFrame = frame(2)
        await processor.stream(newFrame, for: b)
        await processor.finish(b, frames: [newFrame])
        try await settle { model.isExtractionComplete }
        XCTAssertEqual(model.extractedFrames, [newFrame])
        XCTAssertEqual(model.selectedVideoURL, b)
        XCTAssertNil(model.errorBannerMessage)
    }
    func testCancelDeletesSessionAndRejectsLateCompletion() async throws {
        let (root, processor, _, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        let directory = try XCTUnwrap(model.activeSessionDirectory)
        model.cancelProcessing()
        XCTAssertEqual(model.state, .upload)
        XCTAssertEqual(model.bannerMessage, "Extraction cancelled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        await processor.stream(frame(10), for: url)
        await processor.finish(url, frames: [frame(10)])
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(model.extractedFrames.isEmpty)
        XCTAssertFalse(model.isExtractionComplete)
        XCTAssertNil(model.errorBannerMessage)
    }
    func testPerURLRestorePicksDedupeConsumeAndReset() async throws {
        let (root, processor, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.mov"), b = root.appendingPathComponent("b.mov")
        let saved = PersistedSession(videoPath: a.path, pickTimestamps: [1], pickSourceIndices: [1],
                                    lastViewMode: "grid", lastFrameIndex: 0, selectedExportFormat: "TIFF")
        store.save(saved)
        model.startProcessing(videoURL: a)
        XCTAssertEqual(model.consumePendingRestore(), saved)
        XCTAssertNil(model.consumePendingRestore())
        try await waitForRequest(a, processor: processor)
        let pick = frame(1)
        model.addTheatricalPick(pick)
        model.addTheatricalPick(frame(1.001))
        XCTAssertEqual(model.consumeTheatricalPicks(), [pick])
        XCTAssertTrue(model.consumeTheatricalPicks().isEmpty)
        model.startProcessing(videoURL: b)
        XCTAssertNil(model.pendingRestore)
        XCTAssertEqual(store.load()?.videoPath, b.path)
        XCTAssertEqual(store.load()?.pickTimestamps, [])
        await processor.fail(a)
        try await waitForRequest(b, processor: processor)
        model.resetToUpload()
        await processor.fail(b)
        XCTAssertNil(store.load())
        XCTAssertEqual(model.state, .upload)
    }
    func testCurrentFailureShowsBannerAndCleansUpWithoutDelayedReset() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("bad.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        let directory = try XCTUnwrap(model.activeSessionDirectory)
        await processor.fail(url)
        try await settle { model.state == .upload }
        XCTAssertNotNil(model.errorBannerMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertFalse(model.isExtractionComplete)
    }

    func testCancellationErrorIsNeverAnErrorBanner() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("cancel.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        await processor.fail(url, error: CancellationError())
        try await settle { model.state == .upload }
        XCTAssertNil(model.errorBannerMessage)
        XCTAssertEqual(model.bannerMessage, "Extraction cancelled")
    }

    func testInvalidDurationNeverStartsExtraction() async throws {
        for duration in [0.0, -1, Double.nan, Double.infinity] {
            let (root, processor, _, model) = try fixture()
            defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
            await processor.setDuration(duration)
            let url = root.appendingPathComponent("invalid.mov")
            model.startProcessing(videoURL: url)
            let directory = try XCTUnwrap(model.activeSessionDirectory)
            try await settle { model.state == .upload }
            let requestedExtraction = await processor.hasRequest(url)
            XCTAssertFalse(requestedExtraction)
            XCTAssertNotNil(model.errorBannerMessage)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        }
    }

    func testSupersededSuccessfulCompletionCannotReplaceNewResults() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.mov"), b = root.appendingPathComponent("b.mov")
        model.startProcessing(videoURL: a)
        try await waitForRequest(a, processor: processor)
        model.startProcessing(videoURL: b)
        try await waitForRequest(b, processor: processor)
        let newFrame = frame(2)
        await processor.finish(b, frames: [newFrame], skipped: 1)
        try await settle { model.isExtractionComplete }
        await processor.finish(a, frames: [frame(99)], skipped: 9)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(model.extractedFrames, [newFrame])
        XCTAssertEqual(model.selectedVideoURL, b)
        XCTAssertEqual(model.skippedFrameCount, 1)
        XCTAssertNil(model.errorBannerMessage)
    }

    func testTheaterPicksPersistAndSurvivePausedCompletion() async throws {
        let (root, processor, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("theater.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        let first = frame(0), second = frame(1)
        await processor.stream(first, for: url)
        try await settle { model.extractedFrames.count == 1 }
        model.addTheatricalPick(first)
        model.addTheatricalPick(first)
        model.theater.handle(.left)
        await processor.stream(second, for: url)
        try await settle { model.extractedFrames.count == 2 }
        XCTAssertEqual(model.theater.scrubIndex, 0)
        XCTAssertEqual(store.load()?.pickTimestamps, [0])
        await processor.finish(url, frames: [first, second])
        try await settle { model.isExtractionComplete }
        model.advanceTheater()
        XCTAssertEqual(model.state, .processing)
        model.theater.handle(.return)
        model.advanceTheater()
        XCTAssertEqual(model.state, .results)
        XCTAssertEqual(model.consumeTheatricalPicks(), [first])
        model.cancelProcessing()
        XCTAssertEqual(model.theater, TheaterState())
    }

    func testEscapeToGridKeepsExtractionRunningAndPicks() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("escape.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        let first = frame(0), second = frame(1)
        await processor.stream(first, for: url)
        try await settle { model.extractedFrames.count == 1 }
        model.addTheatricalPick(first)
        model.state = .results // Theater Escape action
        model.advanceTheater()
        XCTAssertEqual(model.theater.scrubIndex, 0)
        await processor.finish(url, frames: [first, second])
        try await settle { model.isExtractionComplete }
        XCTAssertEqual(model.state, .results)
        XCTAssertEqual(model.extractedFrames.count, 2)
        XCTAssertEqual(model.consumeTheatricalPicks(), [first])
    }

    func testTheaterPickPreservesPendingRestoreAndExportFormat() throws {
        let (root, _, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("saved.mov")
        model.selectedVideoURL = url
        model.pendingRestore = PersistedSession(videoPath: url.path, pickTimestamps: [4],
            pickSourceIndices: [4], lastViewMode: "grid", lastFrameIndex: 0, selectedExportFormat: "TIFF")
        let current = frame(1)
        model.extractedFrames = [current]
        model.addTheatricalPick(current)
        XCTAssertEqual(store.load()?.pickTimestamps, [4, 1])
        XCTAssertEqual(store.load()?.pickSourceIndices, [4, 0])
        XCTAssertEqual(store.load()?.selectedExportFormat, "TIFF")
        XCTAssertNotNil(model.pendingRestore)
    }


    func testReextractRetainsBoundaryPicksAndExactNudges() async throws {
        let (root, processor, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        model.extractionDensity = .twoSeconds
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        let initialDensity = await processor.lastDensity
        XCTAssertEqual(initialDensity, .twoSeconds)
        await processor.finish(url, frames: [frame(0), frame(2), frame(4)])
        try await settle { model.isExtractionComplete }
        let oldDirectory = try XCTUnwrap(model.activeSessionDirectory)
        let oldFrames = model.extractedFrames
        let task = Task { try await model.reextractFrames(density: .threeSeconds,
            picks: [frame(0.5), frame(0.25), frame(2.5), frame(6.501), frame(.nan)]) }
        try await waitForRequest(url, processor: processor)
        XCTAssertTrue(model.isReextracting)
        XCTAssertEqual(model.extractedFrames, oldFrames)
        let replacements = [frame(0), frame(3), frame(6)]
        await processor.finish(url, frames: replacements, skipped: 1)
        let picks = try await task.value
        XCTAssertEqual(picks.map(\.timestamp), [0.5, 2.5])
        XCTAssertEqual(picks.map(\.id), Array(replacements.prefix(2)).map(\.id))
        XCTAssertEqual(model.extractedFrames, replacements)
        XCTAssertEqual(model.extractionDensity, .threeSeconds)
        XCTAssertEqual(model.extractionInterval, 3)
        XCTAssertEqual(model.skippedFrameCount, 1)
        XCTAssertFalse(model.isReextracting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldDirectory.path))
        XCTAssertEqual(store.load()?.pickTimestamps, [0.5, 2.5])
        XCTAssertEqual(store.load()?.pickSourceIndices, [0, 1])
    }

    func testFailedReextractKeepsOldResultsAndSession() async throws {
        let (root, processor, store, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        await processor.finish(url, frames: [frame(0)])
        try await settle { model.isExtractionComplete }
        let oldFrames = model.extractedFrames
        let oldDirectory = model.activeSessionDirectory
        let oldSession = store.load()
        let task = Task { try await model.reextractFrames(density: .fiveSeconds, picks: oldFrames) }
        try await waitForRequest(url, processor: processor)
        await processor.fail(url)
        do { _ = try await task.value; XCTFail("Expected failure") } catch {}
        XCTAssertEqual(model.extractedFrames, oldFrames)
        XCTAssertEqual(model.activeSessionDirectory, oldDirectory)
        XCTAssertEqual(model.extractionDensity, .auto)
        XCTAssertEqual(store.load(), oldSession)
        XCTAssertTrue(model.isExtractionComplete)
        XCTAssertFalse(model.isReextracting)
    }

    func testResetRejectsLateReextractCompletion() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        await processor.finish(url, frames: [frame(0)])
        try await settle { model.isExtractionComplete }
        let task = Task { try await model.reextractFrames(density: .fiveSeconds, picks: []) }
        try await waitForRequest(url, processor: processor)
        model.resetToUpload()
        await processor.finish(url, frames: [frame(5)])
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(model.extractedFrames.isEmpty)
        XCTAssertNil(model.activeSessionDirectory)
        XCTAssertEqual(model.state, .upload)
    }

    func testCallerCancellationKeepsResultsAndCleansReplacementDirectory() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        await processor.finish(url, frames: [frame(0)])
        try await settle { model.isExtractionComplete }
        let oldFrames = model.extractedFrames
        let task = Task { try await model.reextractFrames(density: .tenSeconds, picks: oldFrames) }
        try await waitForRequest(url, processor: processor)
        task.cancel()
        // A decoder that ignores cancellation must still never publish its result.
        await processor.finish(url, frames: [frame(10)])
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(model.extractedFrames, oldFrames)
        XCTAssertFalse(model.isReextracting)
        let directories = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("StillMarker"), includingPropertiesForKeys: nil)
        XCTAssertEqual(directories.count, 1)
        XCTAssertEqual(directories.first?.resolvingSymlinksInPath(), model.activeSessionDirectory?.resolvingSymlinksInPath())
    }

    func testConcurrentDensityChangeIsRejectedWithoutReplacingPendingRequest() async throws {
        let (root, processor, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("density.mov")
        model.startProcessing(videoURL: url)
        try await waitForRequest(url, processor: processor)
        await processor.finish(url, frames: [frame(0), frame(1)])
        try await settle { model.isExtractionComplete }
        let task = Task { try await model.reextractFrames(density: .twoSeconds, picks: []) }
        try await waitForRequest(url, processor: processor)
        XCTAssertTrue(model.isReextracting)
        do {
            _ = try await model.reextractFrames(density: .tenSeconds, picks: [])
            XCTFail("A busy density selector must not replace the pending extraction")
        } catch { XCTAssertTrue(error is VideoProcessingError) }
        let density = await processor.lastDensity
        XCTAssertEqual(density, .twoSeconds)
        await processor.finish(url, frames: [frame(0), frame(2)])
        _ = try await task.value
        XCTAssertEqual(model.extractionDensity, .twoSeconds)
        XCTAssertFalse(model.isReextracting)
    }

    func testReextractRequiresCompletedExtraction() async throws {
        let (root, _, _, model) = try fixture()
        defer { model.cleanupTempFiles(); try? FileManager.default.removeItem(at: root) }
        do { _ = try await model.reextractFrames(density: .oneSecond, picks: []); XCTFail("Expected failure") }
        catch { XCTAssertTrue(error is VideoProcessingError) }
        XCTAssertFalse(model.isReextracting)
        XCTAssertNil(model.activeSessionDirectory)
    }

}
