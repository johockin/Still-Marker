import XCTest
@testable import StillMarkerCore

final class FrameScheduleTests: XCTestCase {
    func testAdaptiveBracketsAndBoundaries() {
        for (duration, interval) in [(0.5, 1.0), (59.9, 1), (60, 2), (299.9, 2), (300, 5),
                                     (1799.9, 5), (1800, 10), (5399.9, 10), (5400, 15)] {
            XCTAssertEqual(FrameSchedule.adaptiveInterval(forDuration: duration), interval)
        }
    }
    func testDensityChoicesAndSchedules() throws {
        XCTAssertEqual(ExtractionDensity.allCases.map(\.rawValue), [0, 1, 2, 3, 5, 10])
        for density in ExtractionDensity.allCases {
            let interval = density.interval(forDuration: 301)
            XCTAssertEqual(interval, density == .auto ? 5 : Double(density.rawValue))
            XCTAssertEqual(FrameSchedule.timestamps(duration: 21, offset: 0.25, interval: interval),
                           stride(from: 0.25, to: 21.0, by: interval).map { $0 })
            XCTAssertEqual(try JSONDecoder().decode(ExtractionDensity.self,
                from: JSONEncoder().encode(density)), density)
        }
    }
    func testInvalidInputs() {
        for duration in [0, -5, Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(FrameSchedule.timestamps(duration: duration), [])
        }
        for interval in [0, -5, Double.nan, .infinity] {
            XCTAssertEqual(FrameSchedule.timestamps(duration: 8, interval: interval), [])
        }
        XCTAssertEqual(FrameSchedule.timestamps(duration: 8, offset: .nan), [])
        XCTAssertEqual(FrameSchedule.timestamps(duration: 8, maxFrames: 0), [])
    }
    func testOffsetAndHardCap() {
        XCTAssertEqual(FrameSchedule.timestamps(duration: 8, offset: 0.5, interval: 2), [0.5, 2.5, 4.5, 6.5])
        XCTAssertEqual(FrameSchedule.timestamps(duration: 2.5), [0, 1, 2])
        XCTAssertEqual(FrameSchedule.timestamps(duration: 8, offset: 8), [])
        XCTAssertEqual(FrameSchedule.timestamps(duration: 8, offset: -1, interval: 2), [0, 2, 4, 6])
        XCTAssertEqual(FrameSchedule.timestamps(duration: 1e100, maxFrames: 1000).count, 600)
        XCTAssertEqual(FrameSchedule.timestamps(duration: 800, interval: 1, maxFrames: 3), [0, 1, 2])
    }
}
