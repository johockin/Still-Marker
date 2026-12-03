import XCTest
@testable import StillMarkerCore

final class TempFrameStoreTests: XCTestCase {
    func testCreationCleanupAndOwnership() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = TempFrameStore(baseDirectory: base)
        let session = try store.makeSessionDirectory()
        XCTAssertEqual(session.deletingLastPathComponent().lastPathComponent, "StillMarker")
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.path))
        let frame = store.frameFileURL(in: session, frameID: UUID())
        XCTAssertEqual(frame.deletingLastPathComponent(), session)
        XCTAssertEqual(frame.pathExtension, "jpg")
        store.cleanupSessionDirectory(base)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.path))
        store.cleanupSessionDirectory(session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
    }
    func testSweepKeepsActiveAndRecent() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = TempFrameStore(baseDirectory: base)
        let stale = try store.makeSessionDirectory()
        let active = try store.makeSessionDirectory()
        let recent = try store.makeSessionDirectory()
        for url in [stale, active] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: url.path)
        }
        store.sweepStaleSessions(excluding: active)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: active.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
    }
}
