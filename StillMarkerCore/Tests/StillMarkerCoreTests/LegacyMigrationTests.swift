import Foundation
import XCTest
@testable import StillMarkerCore

final class LegacyMigrationTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var source: URL { root.appendingPathComponent("old") }
    private var destination: URL { root.appendingPathComponent("new") }
    private var preferences: URL { root.appendingPathComponent("old.plist") }
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("nested"), withIntermediateDirectories: true)
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        try Data("session".utf8).write(to: source.appendingPathComponent("session.json"))
        try Data([1, 2, 3]).write(to: source.appendingPathComponent("nested/.hidden"))
        try PropertyListSerialization.data(fromPropertyList: ["appearance": "dark", "gridZoom": 240], format: .binary, options: 0).write(to: preferences)
    }
    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }
    private func migrate() {
        LegacyMigration.run(source: source, destination: destination, preferences: preferences, defaults: defaults)
    }
    func testCopiesEverythingLeavesSourceUntouchedAndRunsOnce() throws {
        let before = try Data(contentsOf: source.appendingPathComponent("session.json"))
        migrate()
        for name in ["session.json", "nested/.hidden"] {
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent(name)), try Data(contentsOf: destination.appendingPathComponent(name)))
        }
        XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("session.json")), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(LegacyMigration.markerName).path))
        try FileManager.default.removeItem(at: destination.appendingPathComponent("session.json"))
        migrate()
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("session.json").path))
    }
    func testExistingSessionSkipsMigration() throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: destination.appendingPathComponent("session.json"))
        migrate()
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("session.json"), encoding: .utf8), "new")
        XCTAssertNil(defaults.object(forKey: "appearance"))
    }
    func testMissingSourceDoesNotCrash() throws {
        try FileManager.default.removeItem(at: source)
        migrate()
        XCTAssertNil(SessionStore(fileURL: destination.appendingPathComponent("session.json")).load())
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(LegacyMigration.markerName).path))
    }
    func testUnreadableSourceAndPreferencesLogAndContinue() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: source.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: source.path) }
        var logs: [String] = []
        LegacyMigration.run(source: source, destination: destination, preferences: preferences, defaults: defaults,
            read: { _ in throw CocoaError(.fileReadNoPermission) }, log: { logs.append($0) })
        XCTAssertTrue(logs.contains { $0.contains("Session copy failed") })
        XCTAssertTrue(logs.contains { $0.contains("Preferences import failed") })
        XCTAssertNil(SessionStore(fileURL: destination.appendingPathComponent("session.json")).load())
    }
    func testImportsPreferencesWithoutOverwritingAndOnlyOnce() throws {
        defaults.set("light", forKey: "appearance")
        migrate()
        XCTAssertEqual(defaults.string(forKey: "appearance"), "light")
        XCTAssertEqual(defaults.integer(forKey: "gridZoom"), 240)
        defaults.removeObject(forKey: "gridZoom")
        migrate()
        XCTAssertNil(defaults.object(forKey: "gridZoom"))
    }
}
