import XCTest
import AppKit
@testable import StillMarkerCore

final class NativeFrameGridTests: XCTestCase {
    func testColumnsRectsAndWidthCap() {
        for width: CGFloat in [60, 400, 800, 1440, 2400] {
            for zoom in [100.0, 140, 180, 220, 260, 300, 320] {
                let grid = GridGeometry(width: width, count: 1000, zoom: zoom)
                XCTAssertGreaterThanOrEqual(grid.columns, 1)
                XCTAssertLessThanOrEqual(grid.itemSize.width, 360)
                XCTAssertEqual(grid.rect(at: grid.columns).minY, 24 + grid.itemSize.height + 6)
                XCTAssertLessThanOrEqual(grid.rect(at: 999).maxY, grid.contentHeight)
                XCTAssertGreaterThanOrEqual(grid.rect(at: 0).minX, 0)
            }
        }
    }
    func testAutoSizingMatchesPresentation() {
        for count in [0, 59, 60, 199, 200, 399, 400, 1000] {
            let auto = GridGeometry(width: 1200, count: count, zoom: 0)
            let manual = GridGeometry(width: 1200, count: count, zoom: ResultsPresentation.thumbnailSize(frameCount: count, zoom: 0))
            XCTAssertEqual(auto, manual)
        }
    }
    func testFollowStopsImmediatelyAndOnlyUserBottomReengages() {
        var state = GridFollowState()
        XCTAssertGreaterThan(state.nextOffset(current: 100, bottom: 500, elapsed: 1/60), 100)
        state.beginInteraction()
        XCTAssertEqual(state.nextOffset(current: 100, bottom: 500, elapsed: 1/60), 100)
        state.userMoved(offset: 90, bottom: 500); state.endInteraction()
        XCTAssertFalse(state.following)
        XCTAssertEqual(state.nextOffset(current: 90, bottom: 900, elapsed: 1), 90)
        state.beginInteraction(); state.userMoved(offset: 900, bottom: 900); state.endInteraction()
        XCTAssertTrue(state.following)
        state.reveal(); XCTAssertFalse(state.following)
    }
    func testFollowIsSubpixelMonotonicAndDoesNotOvershoot() {
        let state = GridFollowState()
        var y: CGFloat = 0
        for _ in 0..<200 {
            let next = state.nextOffset(current: y, bottom: 101.25, elapsed: 1/120)
            XCTAssertGreaterThanOrEqual(next, y); XCTAssertLessThanOrEqual(next, 101.25)
            y = next
        }
        XCTAssertEqual(y, 101.25, accuracy: 0.25)
    }
    @MainActor private func fixture(_ count: Int) throws -> [Frame] {
        let image = NSImage(cgImage: try ImageUtilitiesTests.makeImage(width: 160, height: 90), size: CGSize(width: 160, height: 90))
        return (0..<count).map { Frame(timestamp: Double($0), thumbnail: image) }
    }
    @MainActor func testProgressiveLoadingAndPreviewLanding() throws {
        let grid = NativeFrameGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        defer { grid.stop() }
        grid.layoutSubtreeIfNeeded()
        let frames = try fixture(1000)
        grid.update(frames: frames, picked: [], zoom: 140, complete: true)
        XCTAssertEqual(grid.visibleItemCount, 32)
        grid.update(frames: frames, picked: [730], zoom: 140, complete: true, reveal: 730)
        grid.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(grid.visibleItemCount, 731)
        XCTAssertTrue(grid.scrollView.contentView.bounds.intersects(grid.geometry.rect(at: 730)))
        XCTAssertEqual(grid.focusedIndex, 730)
        XCTAssertLessThan(grid.collectionView.visibleItems().count, 100)
    }
    @MainActor func testNativeKeyboardPickNavigationAndClickCallbacks() throws {
        let grid = NativeFrameGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        defer { grid.stop() }
        grid.layoutSubtreeIfNeeded()
        grid.update(frames: try fixture(100), picked: [], zoom: 140, complete: true, reveal: 0)
        var picked: [Int] = [], opened: [Int] = []
        grid.onPick = { picked.append($0) }; grid.onOpen = { opened.append($0) }
        grid.collectionView.onKey?(124)
        XCTAssertEqual(grid.focusedIndex, 1)
        grid.collectionView.onKey?(125)
        XCTAssertEqual(grid.focusedIndex, 1 + grid.geometry.columns)
        grid.collectionView.onKey?(49); grid.collectionView.onKey?(35)
        XCTAssertEqual(picked, [1 + grid.geometry.columns, 1 + grid.geometry.columns])
        grid.collectionView.onClick?(7)
        XCTAssertEqual(opened, [7])
        XCTAssertEqual(grid.focusedIndex, 7)
    }
    @MainActor func testLoupeIsAboveScrollViewAndDisabledDuringExtraction() throws {
        let grid = NativeFrameGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        defer { grid.stop() }
        grid.layoutSubtreeIfNeeded()
        let frames = try fixture(100)
        grid.update(frames: frames, picked: [], zoom: 140, complete: false)
        let center = grid.geometry.rect(at: 1)
        let loupe = try XCTUnwrap(grid.layer?.sublayers?.last)
        grid.collectionView.onHover?(CGPoint(x: center.midX, y: center.midY))
        XCTAssertTrue(loupe.isHidden)
        grid.update(frames: frames, picked: [], zoom: 140, complete: true)
        grid.collectionView.layoutSubtreeIfNeeded()
        grid.collectionView.onHover?(CGPoint(x: center.midX, y: center.midY))
        XCTAssertFalse(loupe.isHidden)
        XCTAssertEqual(loupe.bounds.width, center.width * 1.8, accuracy: 0.01)
        XCTAssertNotNil(loupe.animation(forKey: "grow"))
        let other = grid.geometry.rect(at: 2)
        grid.collectionView.onHover?(CGPoint(x: other.midX, y: other.midY))
        XCTAssertNil(loupe.animation(forKey: "grow"), "Cell-to-cell movement must not slide or regrow")
        grid.scrollView.onUserBegin?()
        XCTAssertTrue(loupe.isHidden)
    }
    @MainActor func testHeadless300FrameRenderAtTwoZooms() throws {
        let frames = try fixture(300)
        for zoom in [100.0, 320] {
            let grid = NativeFrameGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
            defer { grid.stop() }
            grid.layoutSubtreeIfNeeded()
            grid.update(frames: frames, picked: [0, 3, 12], zoom: zoom, complete: true)
            // Drive progressive batches headlessly, without a window or application launch.
            while grid.visibleItemCount < frames.count {
                grid.update(frames: frames, picked: [0, 3, 12], zoom: zoom, complete: true)
            }
            grid.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(grid.bitmapImageRepForCachingDisplay(in: grid.bounds))
            grid.cacheDisplay(in: grid.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 3000, "Must contain rendered cells, not an empty viewport")
            XCTAssertEqual(grid.visibleItemCount, 300)
            XCTAssertFalse(grid.collectionView.visibleItems().isEmpty)
            if let destination = ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"] {
                let directory = URL(fileURLWithPath: destination, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: directory.appendingPathComponent("grid-300-zoom-\(Int(zoom)).png"))
            }
        }
    }
}
