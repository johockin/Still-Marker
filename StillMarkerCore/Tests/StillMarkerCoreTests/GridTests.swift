import XCTest
import AppKit
@testable import StillMarkerCore

final class GridTests: XCTestCase {
    func testColumnsZoomAndMaximumWidth() {
        for zoom in [100.0, 140, 180, 220, 260, 300, 320] {
            let grid = GridGeometry(width: 1200, count: 1000, zoom: zoom)
            XCTAssertEqual(grid.columns, Int(1126 / (zoom + 6)))
            XCTAssertLessThanOrEqual(grid.cellSize.width, 360)
            XCTAssertEqual(grid.cellSize.height, grid.cellSize.width * 9 / 16)
            XCTAssertLessThanOrEqual(grid.rect(at: grid.columns - 1).maxX, 1160)
        }
        XCTAssertEqual(GridGeometry(width: 500, count: 1, zoom: 320).cellSize.width, 360)
        XCTAssertEqual(GridGeometry(width: 40, count: 1, zoom: 320).columns, 1)
    }
    func testAutomaticSizingAndIndexRects() {
        for (count, size) in [(59, 220.0), (60, 180), (199, 180), (200, 140), (399, 140), (400, 120)] {
            let auto = GridGeometry(width: 1000, count: count, zoom: 0)
            XCTAssertEqual(auto, GridGeometry(width: 1000, count: count, zoom: size))
            XCTAssertEqual(auto.rect(at: 0).origin, CGPoint(x: 40, y: 24))
            XCTAssertEqual(auto.rect(at: auto.columns).minY, 30 + auto.cellSize.height)
            XCTAssertEqual(auto.contentSize.height, auto.rect(at: count - 1).maxY + 24)
        }
        XCTAssertEqual(GridGeometry(width: 1000, count: 0, zoom: 0).contentSize.height, 48)
    }
    func testVisibleRangeIsBoundedForThousandFrames() {
        let grid = GridGeometry(width: 1000, count: 1000, zoom: 140)
        let visible = grid.indices(in: CGRect(x: 0, y: 2000, width: 1000, height: 600))
        XCTAssertLessThan(visible.count, 60)
        for index in 0..<1000 where grid.rect(at: index).intersects(CGRect(x: 0, y: 2000, width: 1000, height: 600)) {
            XCTAssertTrue(visible.contains(index))
        }
        XCTAssertTrue(grid.indices(in: CGRect(x: 0, y: 100000, width: 1000, height: 600)).isEmpty)
    }
    func testFollowDisengagesImmediatelyAndOnlyHumanBottomRearms() {
        var state = GridFollowState()
        XCTAssertEqual(state.target(bottom: 500, extracting: true), 500)
        state.beginManualScroll()
        XCTAssertNil(state.target(bottom: 500, extracting: true))
        state.endManualScroll(offset: 200, bottom: 500)
        XCTAssertNil(state.target(bottom: 700, extracting: true))
        XCTAssertNil(state.target(bottom: 200, extracting: true), "Resize must not re-arm follow")
        state.beginManualScroll()
        XCTAssertNil(state.target(bottom: 700, extracting: true))
        state.endManualScroll(offset: 700, bottom: 700)
        XCTAssertEqual(state.target(bottom: 900, extracting: true), 900)
        XCTAssertNil(state.target(bottom: 900, extracting: false))
        state.revealFrame()
        XCTAssertNil(state.target(bottom: 900, extracting: true))
    }

    func testDisplayLinkStepsAreSubpixelAndConverge() {
        let step = GridFollowState.nextOffset(current: 0, target: 100, elapsed: 1.0 / 60)
        XCTAssertGreaterThan(step, 0)
        XCTAssertLessThan(step, 100)
        XCTAssertNotEqual(step, step.rounded())
        var offset = 0.0
        for _ in 0..<120 { offset = GridFollowState.nextOffset(current: offset, target: 100, elapsed: 1.0 / 60) }
        XCTAssertEqual(offset, 100)
        XCTAssertEqual(GridFollowState.nextOffset(current: 50, target: 100, elapsed: 0), 50)
    }

    @MainActor func testLoupeIsGatedFloatingAndStableAndScrollInterrupts() throws {
        let grid = NativeResultsGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 640))
        let frames = fixture(300)
        grid.update(frames: frames, picks: [8], zoom: 100, extractionComplete: false, focusedIndex: 0)
        grid.layoutSubtreeIfNeeded()
        let rect = grid.geometry.rect(at: 8)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let overlay = try XCTUnwrap(grid.subviews.last)
        let layer = try XCTUnwrap(overlay.layer?.sublayers?.first)
        grid.collectionView.onPoint?(point)
        XCTAssertTrue(layer.isHidden)
        grid.update(frames: frames, picks: [8], zoom: 100, extractionComplete: true, focusedIndex: 0)
        grid.collectionView.onPoint?(point)
        XCTAssertFalse(layer.isHidden)
        XCTAssertEqual(layer.frame.width, rect.width * 1.8, accuracy: 0.01)
        XCTAssertEqual(layer.frame.height, rect.height * 1.8, accuracy: 0.01)
        XCTAssertLessThan(layer.frame.minY, rect.minY, "Loupe extends beyond the row")
        XCTAssertFalse(overlay.layer!.masksToBounds)
        XCTAssertNil(overlay.hitTest(point), "Overlay must never steal hover or clicks")
        let original = layer.frame
        grid.collectionView.onPoint?(CGPoint(x: point.x + 1, y: point.y + 1))
        XCTAssertEqual(layer.frame, original, "Pointer movement within a cell cannot move the loupe")
        XCTAssertNotNil(layer.animation(forKey: "grow"))
        grid.scrollView.onManualStart?()
        XCTAssertTrue(layer.isHidden)
        XCTAssertFalse(grid.follow.isFollowing)
        grid.scrollView.onManualEnd?()
        XCTAssertFalse(grid.follow.isFollowing)
    }

    @MainActor func testCopyTargetsHoverThenFocusAndIgnoresEmptyGrid() {
        let grid = NativeResultsGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 640))
        var copied: [Int] = []
        grid.onCopy = { copied.append($0) }
        grid.collectionView.copy(nil)
        XCTAssertTrue(copied.isEmpty)
        grid.update(frames: fixture(20), picks: [], zoom: 100, extractionComplete: true, focusedIndex: 3)
        grid.layoutSubtreeIfNeeded()
        grid.collectionView.copy(nil)
        let rect = grid.geometry.rect(at: 7)
        grid.collectionView.onPoint?(CGPoint(x: rect.midX, y: rect.midY))
        grid.collectionView.copy(nil)
        grid.collectionView.onPoint?(nil)
        grid.collectionView.copy(nil)
        XCTAssertEqual(copied, [3, 7, 3])
    }

    @MainActor private func fixture(_ count: Int) -> [Frame] {
        (0..<count).map { index in
            let image = NSImage(size: CGSize(width: 160, height: 90), flipped: false) { rect in
                NSColor(calibratedHue: CGFloat(index % 30) / 30, saturation: 0.6, brightness: 0.75, alpha: 1).setFill()
                rect.fill()
                ("Frame \(index + 1)" as NSString).draw(at: CGPoint(x: 12, y: 36), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
                return true
            }
            return Frame(timestamp: Double(index), thumbnail: image)
        }
    }

    @MainActor func testHeadless300FrameRenderAtTwoZooms() throws {
        let frames = fixture(300)
        for zoom in [100.0, 300.0] {
            let grid = NativeResultsGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 640))
            grid.update(frames: frames, picks: [0, 3, 299], zoom: zoom, extractionComplete: true, focusedIndex: 0)
            grid.layoutSubtreeIfNeeded()
            grid.collectionView.layoutSubtreeIfNeeded()
            XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 300)
            XCTAssertGreaterThan(grid.collectionView.visibleItems().count, 0)
            XCTAssertLessThan(grid.collectionView.visibleItems().count, 100)
            let bitmap = try XCTUnwrap(grid.bitmapImageRepForCachingDisplay(in: grid.bounds))
            grid.cacheDisplay(in: grid.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 2000)
            if let path = ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: directory.appendingPathComponent("grid-300-zoom-\(Int(zoom)).png"))
            }
            print("HEADLESS grid: 300 frames, zoom \(Int(zoom)), \(grid.geometry.columns) columns, \(png.count) PNG bytes")
        }
    }

    @MainActor func testCardAppearancePreservesPortraitImageAndReadableBadges() throws {
        let image = NSImage(size: CGSize(width: 30, height: 90), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let card = GridCardView(frame: CGRect(x: 0, y: 0, width: 180, height: 101))
            card.appearance = NSAppearance(named: appearance)
            card.frameImage = Frame(timestamp: 65, thumbnail: image)
            card.picked = true
            card.showTimecode = true
            let bitmap = try XCTUnwrap(card.bitmapImageRepForCachingDisplay(in: card.bounds))
            card.cacheDisplay(in: card.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 1000)
            // The portrait must stay centered with neutral pillarboxes in either appearance.
            let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            let pillar = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(center.redComponent, 0.8)
            XCTAssertLessThan(center.greenComponent, 0.2)
            XCTAssertEqual(pillar.redComponent, pillar.greenComponent, accuracy: 0.03)
            XCTAssertEqual(pillar.greenComponent, pillar.blueComponent, accuracy: 0.03)
            if let path = ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"] {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try png.write(to: url.appendingPathComponent("card-\(appearance.rawValue).png"))
            }
        }
    }

    @MainActor func testProgressiveAppendPicksKeyboardAndReveal() throws {
        let frames = fixture(1000)
        let grid = NativeResultsGrid(frame: CGRect(x: 0, y: 0, width: 1000, height: 640))
        grid.update(frames: Array(frames.prefix(8)), picks: [], zoom: 140, extractionComplete: false, focusedIndex: 0)
        grid.layoutSubtreeIfNeeded()
        grid.update(frames: frames, picks: [0], zoom: 140, extractionComplete: true, focusedIndex: 0)
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 1000)
        let card = try XCTUnwrap(grid.collectionView.item(at: IndexPath(item: 0, section: 0))?.view as? GridCardView)
        XCTAssertTrue(card.picked)
        var focused = -1
        var picked = -1
        var opened = -1
        grid.onFocus = { focused = $0 }
        grid.onPick = { picked = $0 }
        grid.onOpen = { opened = $0 }
        for code: UInt16 in [124, 49, 36] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            grid.collectionView.keyDown(with: event)
        }
        XCTAssertEqual(focused, 1)
        XCTAssertEqual(picked, 1)
        XCTAssertEqual(opened, 1)
        grid.reveal(777)
        grid.layoutSubtreeIfNeeded()
        XCTAssertTrue(grid.scrollView.documentVisibleRect.intersects(grid.geometry.rect(at: 777)))
        XCTAssertFalse(grid.follow.isFollowing)
        XCTAssertLessThan(grid.collectionView.visibleItems().count, 100)
    }
}
