import XCTest
@testable import StillMarkerCore

final class ResultsPresentationTests: XCTestCase {
    func testAutomaticThumbnailSizeBoundaries() {
        for (count, expected) in [(0, 220.0), (59, 220), (60, 180), (199, 180),
                                  (200, 140), (399, 140), (400, 120), (600, 120)] {
            XCTAssertEqual(ResultsPresentation.thumbnailSize(frameCount: count, zoom: 0), expected)
        }
    }

    func testManualZoomOverridesFrameCount() {
        for count in [1, 60, 200, 400] {
            XCTAssertEqual(ResultsPresentation.thumbnailSize(frameCount: count, zoom: 260), 260)
        }
    }

    func testDescriptionUsesMomentsOnlyOverTenMinutes() {
        XCTAssertEqual(ResultsPresentation.gridDescription(frameCount: 48, interval: 2, duration: 600),
                       "48 frames · 1 every 2s")
        XCTAssertEqual(ResultsPresentation.gridDescription(frameCount: 320, interval: 10, duration: 4320),
                       "320 moments · 1 every 10s across 1h 12m")
        XCTAssertEqual(ResultsPresentation.gridDescription(frameCount: 80, interval: 0.5, duration: 601),
                       "80 moments · 1 every 0.5s across 10m")
        XCTAssertEqual(ResultsPresentation.gridDescription(frameCount: 10, interval: 1.25, duration: 30),
                       "10 frames · 1 every 1.2s")
    }
}
