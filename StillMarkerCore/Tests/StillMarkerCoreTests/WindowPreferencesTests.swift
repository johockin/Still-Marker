import XCTest
@testable import StillMarkerCore

final class WindowPreferencesTests: XCTestCase {
    private func isolated(_ test: (WindowPreferences, UserDefaults) -> Void) {
        let name = "StillMarkerTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        test(WindowPreferences(defaults: defaults), defaults)
    }
    func testWindowSurvivesNewStoreAndKeepsSecondaryDisplay() {
        isolated { store, defaults in
            let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: 30, width: 1920, height: 1080)]
            let frame = CGRect(x: -1600, y: 100, width: 1200, height: 800)
            store.save(frame)
            XCTAssertEqual(WindowPreferences(defaults: defaults).restoredFrame(displays: screens), frame)
        }
    }
    func testRemovedDisplayAndOversizeFrameAreFullyVisible() {
        isolated { store, _ in
            let screen = CGRect(x: 30, y: 50, width: 1280, height: 720)
            store.save(CGRect(x: -4000, y: -300, width: 2000, height: 1500))
            XCTAssertEqual(store.restoredFrame(displays: [screen]), screen)
            store.save(CGRect(x: 1200, y: 700, width: 900, height: 650))
            XCTAssertTrue(screen.contains(store.restoredFrame(displays: [screen])!))
        }
    }
    func testDefaultsMalformedAndSmallDisplay() {
        isolated { store, defaults in
            let screen = CGRect(x: 100, y: 200, width: 640, height: 480)
            defaults.set([1, 2], forKey: "mainWindowFrame")
            XCTAssertEqual(store.restoredFrame(displays: [screen]), screen.insetBy(dx: 48, dy: 36))
            store.save(CGRect(x: 0, y: 0, width: 1000, height: 1000))
            XCTAssertEqual(store.restoredFrame(displays: [screen]), screen)
            XCTAssertNil(store.restoredFrame(displays: []))
        }
    }
    func testLegendDismissalSurvivesNewStoreAndIsIsolated() {
        isolated { store, defaults in
            XCTAssertTrue(store.showsLegend)
            store.dismissLegend()
            XCTAssertFalse(WindowPreferences(defaults: defaults).showsLegend)
            isolated { other, _ in XCTAssertTrue(other.showsLegend) }
        }
    }
}
