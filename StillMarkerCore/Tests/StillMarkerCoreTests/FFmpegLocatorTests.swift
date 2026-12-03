import XCTest
@testable import StillMarkerCore

final class FFmpegLocatorTests: XCTestCase {
    private func binary(_ words: [UInt32], at url: URL) throws -> URL {
        var bytes = Data()
        for value in words { var big = value.bigEndian; withUnsafeBytes(of: &big) { bytes.append(contentsOf: $0) } }
        try bytes.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
    func testThinFatAndGarbageHeaders() throws {
        let factory = try SyntheticVideoFactory(), url = factory.directory.appendingPathComponent("binary")
        _ = try binary([0xcffaedfe, 0x0c000001], at: url)
        XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [.arm64])
        _ = try binary([0xfeedfacf, 0x01000007], at: url)
        XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [.x86_64])
        for (magic, stride) in [(UInt32(0xcafebabe), 5), (UInt32(0xcafebabf), 8)] {
            var words: [UInt32] = [magic, 2]
            words += [0x0100000c] + Array(repeating: 0, count: stride - 1)
            words += [0x01000007] + Array(repeating: 0, count: stride - 1)
            _ = try binary(words, at: url)
            XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [.arm64, .x86_64])
            _ = try binary(words.map { $0.byteSwapped }, at: url)
            XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [.arm64, .x86_64])
        }
        _ = try binary([0, 0], at: url)
        XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [])
        _ = try binary([0xcafebabe, .max], at: url)
        XCTAssertEqual(FFmpegLocator.binaryArchitectures(at: url), [])
    }
    func testResolutionPriorityAndRosetta() throws {
        let factory = try SyntheticVideoFactory()
        let bundleURL = factory.directory.appendingPathComponent("Test.bundle")
        let resources = bundleURL.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>test.stillmarker</string><key>CFBundlePackageType</key><string>BNDL</string></dict></plist>".utf8).write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: bundleURL))
        let bundled = try binary([0xfeedfacf, 0x0100000c], at: resources.appendingPathComponent("ffmpeg"))
        let system = try binary([0xfeedfacf, 0x0100000c], at: factory.directory.appendingPathComponent("system"))
        let override = try binary([0xfeedfacf, 0x0100000c], at: factory.directory.appendingPathComponent("override"))
        func resolve(_ explicit: String? = nil, _ paths: [String] = [], _ rosetta: Bool = false, environment: [String: String] = [:]) -> URL? {
            FFmpegLocator.resolve(explicitPath: explicit, bundle: bundle, environment: environment, searchPaths: paths, rosettaAvailable: rosetta, hostArch: .arm64)
        }
        XCTAssertEqual(resolve(override.path, [system.path]), override)
        XCTAssertEqual(resolve(nil, [system.path]), bundled)
        XCTAssertEqual(resolve(nil, [], environment: ["STILL_MARKER_FFMPEG_PATH": override.path]), override)
        _ = try binary([0xfeedfacf, 0x01000007], at: bundled)
        XCTAssertEqual(resolve(nil, [system.path], true), system)
        XCTAssertEqual(resolve(nil, [], true), bundled)
        XCTAssertNil(resolve())
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: override.path)
        XCTAssertNil(resolve(override.path))
        XCTAssertEqual(FFmpegLocator.resolve(bundle: bundle, environment: [:], searchPaths: [], rosettaAvailable: false, hostArch: .x86_64), bundled)
    }
}
