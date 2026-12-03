import XCTest
import SwiftUI
@testable import StillMarkerCore

final class TheaterTests: XCTestCase {
    func testDisplayAdvancesOnlyOnOnePointFiveSecondTick() {
        var state = TheaterState()
        XCTAssertEqual(TheaterState.displayInterval, 1.5)
        XCTAssertEqual(state.stripWindow, 0..<0)
        state.tick()
        state.update(frameCount: 3)
        XCTAssertEqual(state.scrubIndex, 0)
        XCTAssertEqual(state.stripWindow, 0..<1)
        state.update(frameCount: 100)
        XCTAssertEqual(state.scrubIndex, 0)
        state.tick()
        XCTAssertEqual(state.scrubIndex, 1)
        XCTAssertEqual(state.stripWindow, 0..<2)
        for _ in 0..<13 { state.tick() }
        XCTAssertEqual(state.scrubIndex, 14)
        XCTAssertEqual(state.stripWindow, 3..<15)
    }
    func testClockCannotOutrunExtractionOrBankTicks() {
        var state = TheaterState()
        state.update(frameCount: 1)
        for _ in 0..<10 { state.tick() }
        XCTAssertEqual(state.scrubIndex, 0)
        state.update(frameCount: 3)
        XCTAssertEqual(state.scrubIndex, 0)
        state.tick()
        XCTAssertEqual(state.scrubIndex, 1)
        state.tick()
        state.tick()
        XCTAssertEqual(state.scrubIndex, 2)
    }
    func testArrowsPauseAndReturnResumesFromShownFrame() {
        var state = TheaterState()
        state.update(frameCount: 15)
        for _ in 0..<14 { state.tick() }
        state.handle(.left)
        XCTAssertTrue(state.isPaused)
        XCTAssertEqual(state.scrubIndex, 13)
        state.update(frameCount: 40)
        state.tick()
        XCTAssertEqual(state.scrubIndex, 13)
        XCTAssertEqual(state.displayedCount, 15)
        state.handle(.right)
        XCTAssertEqual(state.scrubIndex, 14)
        state.handle(.right)
        XCTAssertEqual(state.scrubIndex, 14)
        state.handle(.left)
        state.handle(.return)
        XCTAssertFalse(state.isPaused)
        XCTAssertEqual(state.scrubIndex, 13)
        state.tick()
        XCTAssertEqual(state.scrubIndex, 14)
        state.tick()
        XCTAssertEqual(state.scrubIndex, 15)
    }
    func testSpaceAndPPickShownFrameWithoutChangingPauseState() {
        var state = TheaterState()
        XCTAssertNil(state.handle(.space))
        XCTAssertNil(state.handle(.p))
        state.update(frameCount: 30)
        state.tick()
        for key in [TheaterState.Key.space, .p] {
            let playing = state
            XCTAssertEqual(state.handle(key), 1)
            XCTAssertEqual(state, playing)
        }
        state.handle(.left)
        for key in [TheaterState.Key.space, .p] {
            let paused = state
            XCTAssertEqual(state.handle(key), 0)
            XCTAssertEqual(state, paused)
        }
    }
    func testScrubBoundsOnlyIncludePreviouslyDisplayedFrames() {
        var state = TheaterState()
        state.scrub(by: -1)
        XCTAssertFalse(state.isPaused)
        state.update(frameCount: 50)
        for _ in 0..<29 { state.tick() }
        state.scrub(by: -20)
        XCTAssertEqual(state.scrubIndex, 9)
        XCTAssertTrue(state.stripWindow.contains(9))
        XCTAssertLessThanOrEqual(state.stripWindow.upperBound, state.displayedCount)
        state.scrub(by: -100)
        XCTAssertEqual(state.scrubIndex, 0)
        state.scrub(by: 100)
        XCTAssertEqual(state.scrubIndex, 29)
        state.update(frameCount: 2)
        XCTAssertEqual(state.scrubIndex, 1)
        XCTAssertEqual(state.displayedCount, 2)
    }
    func testCompletionRequiresCatchUpAndExtractionCompletion() {
        var state = TheaterState()
        state.update(frameCount: 3)
        state.tick()
        state.tick()
        XCTAssertFalse(state.shouldSettleIntoGrid)
        state.update(frameCount: 5, complete: true)
        XCTAssertFalse(state.shouldSettleIntoGrid)
        state.handle(.left)
        state.tick()
        XCTAssertFalse(state.shouldSettleIntoGrid)
        state.handle(.return)
        state.tick()
        state.tick()
        XCTAssertFalse(state.shouldSettleIntoGrid)
        state.tick()
        XCTAssertTrue(state.shouldSettleIntoGrid)
        state = TheaterState()
        XCTAssertFalse(state.isPaused)
        XCTAssertFalse(state.shouldSettleIntoGrid)
        XCTAssertEqual(state.displayedCount, 0)
        state.update(frameCount: 0, complete: true)
        XCTAssertFalse(state.shouldSettleIntoGrid)
    }
    func testETARequiresThirtySecondsAndValidRate() {
        var state = TheaterState()
        XCTAssertNil(state.estimatedSecondsRemaining(elapsed: 60, progress: 0.5))
        state.update(frameCount: 20)
        XCTAssertNil(state.estimatedSecondsRemaining(elapsed: 29.9, progress: 0.5))
        XCTAssertEqual(state.estimatedSecondsRemaining(elapsed: 30, progress: 0.25), 90)
        XCTAssertEqual(state.estimatedSecondsRemaining(elapsed: 60, progress: 0.5), 60)
        for progress in [0.0, -1, 1, 2, .nan, .infinity] {
            XCTAssertNil(state.estimatedSecondsRemaining(elapsed: 60, progress: progress))
        }
        XCTAssertNil(state.estimatedSecondsRemaining(elapsed: .infinity, progress: 0.5))
        state.update(frameCount: 20, complete: true)
        XCTAssertNil(state.estimatedSecondsRemaining(elapsed: 60, progress: 0.5))
    }
    @MainActor func testHeadlessTheaterWithPicksLiveAndPaused() throws {
        let frames = (0..<24).map { index in
            let image = NSImage(size: CGSize(width: 640, height: 360), flipped: false) { rect in
                NSColor(calibratedHue: 0.53 + Double(index) / 180, saturation: 0.5, brightness: 0.45, alpha: 1).setFill()
                rect.fill()
                NSColor(calibratedWhite: 0.08, alpha: 1).setFill()
                NSBezierPath(rect: CGRect(x: 0, y: 0, width: 640, height: 95)).fill()
                ("THE COAST / \(index + 1)" as NSString).draw(at: CGPoint(x: 40, y: 170), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.white])
                return true
            }
            return Frame(timestamp: Double(index * 10), thumbnail: image)
        }
        var state = TheaterState()
        state.update(frameCount: frames.count)
        for _ in 0..<19 { state.tick() }
        for paused in [false, true] {
            if paused { state.scrub(by: -11) }
            let scene = TheaterScene(frames: frames, transport: state, filename: "The Coast — fixture.mov",
                                     progress: 0.4, picks: [frames[4], frames[8], frames[19]],
                                     bloomID: paused ? frames[8].id : frames[19].id, remaining: 95,
                                     pick: { _ in }, cancel: {})
                .frame(width: 1000, height: 640)
            let renderer = ImageRenderer(content: scene)
            let cgImage = try XCTUnwrap(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5000)
            XCTAssertEqual(cgImage.width, 1000)
            if let path = ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"] {
                let directory = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: directory.appendingPathComponent("theater-\(paused ? "paused" : "live")-picks.png"))
            }
            print("HEADLESS theater: \(paused ? "paused" : "live"), 24 frames, 3 picks, \(png.count) PNG bytes")
        }
    }
}
