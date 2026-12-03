import AppKit
import XCTest
@testable import StillMarkerCore

final class SessionStoreTests: XCTestCase {
    private var directory: URL = FileManager.default.temporaryDirectory
    private var fileURL: URL { directory.appendingPathComponent("nested/session.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func record(_ times: [Double] = [1], indices: [Int] = [0]) -> PersistedSession {
        PersistedSession(videoPath: "/test.mov", videoBookmark: Data([1, 2]), pickTimestamps: times,
                         pickSourceIndices: indices, lastViewMode: "grid", lastFrameIndex: 0,
                         selectedExportFormat: "PNG (default)", savedAt: Date(timeIntervalSince1970: 123))
    }
    private func frame(_ time: Double) -> Frame { Frame(timestamp: time, thumbnail: NSImage(size: NSSize(width: 1, height: 1))) }

    func testRestoredPickUsesNearestFrameAndPreservesNudge() {
        let frames = [frame(0), frame(1), frame(2)]
        let restored = SessionStore.matchRestoredPicks(saved: record([1.4], indices: [0]), in: frames)
        XCTAssertEqual(restored.sourceIndices, [1])
        XCTAssertEqual(restored.frames.first?.id, frames[1].id)
        XCTAssertEqual(restored.frames.first?.timestamp, 1.4)
    }

    func testRestoredPickTrustsCloseSourceIndexAndPreservesNudge() {
        let frames = [frame(0), frame(0.3), frame(1)]
        let restored = SessionStore.matchRestoredPicks(saved: record([0.4], indices: [0]), in: frames)
        XCTAssertEqual(restored.sourceIndices, [0])
        XCTAssertEqual(restored.frames.first?.timestamp, 0.4)
    }

    func testRestoredPickOutsideToleranceIsOmitted() {
        let restored = SessionStore.matchRestoredPicks(saved: record([4], indices: [0]),
                                                      in: [frame(0), frame(1), frame(2)])
        XCTAssertTrue(restored.frames.isEmpty)
        XCTAssertTrue(restored.sourceIndices.isEmpty)
    }

    func testRoundTripAtomicOverwriteAndClear() throws {
        let store = SessionStore(fileURL: fileURL)
        store.save(record())
        XCTAssertEqual(store.load(), record())
        let replacement = record([3, 5], indices: [1, 2])
        store.save(replacement)
        XCTAssertEqual(store.load(), replacement)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["videoPath", "videoBookmark", "pickTimestamps", "pickSourceIndices", "lastViewMode", "lastFrameIndex", "selectedExportFormat", "savedAt"]))
        store.clear()
        XCTAssertNil(store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }
    func testCorruptJSONReturnsNil() throws {
        let store = SessionStore(fileURL: directory.appendingPathComponent("bad.json"))
        try Data("{oops".utf8).write(to: directory.appendingPathComponent("bad.json"))
        XCTAssertNil(store.load())
    }
    func testMatchingUsesValidatedIndexAndTimestampFallback() {
        let frames = [frame(0), frame(5), frame(10), frame(15)]
        let exact = SessionStore.matchRestoredPicks(saved: record([10], indices: [2]), in: frames)
        XCTAssertEqual(exact.sourceIndices, [2])
        let shifted = SessionStore.matchRestoredPicks(saved: record([10], indices: [0]), in: frames)
        XCTAssertEqual(shifted.frames, [frames[2]])
        let invalid = SessionStore.matchRestoredPicks(saved: record([5, 15], indices: [-1, 999]), in: frames)
        XCTAssertEqual(invalid.sourceIndices, [1, 3])
        let rejected = SessionStore.matchRestoredPicks(saved: record([100], indices: [0]), in: frames)
        XCTAssertTrue(rejected.frames.isEmpty)
        let duplicates = SessionStore.matchRestoredPicks(saved: record([10, 10.1, 10], indices: [2]), in: frames)
        XCTAssertEqual(duplicates.frames, [frames[2]])
        XCTAssertTrue(SessionStore.matchRestoredPicks(saved: record(), in: [], tolerance: 1.5).frames.isEmpty)
        XCTAssertTrue(SessionStore.matchRestoredPicks(saved: record(), in: frames, tolerance: .nan).frames.isEmpty)
    }
}
