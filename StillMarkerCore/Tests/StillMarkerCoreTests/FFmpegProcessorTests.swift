import XCTest
import AppKit
import ImageIO
@testable import StillMarkerCore

final class FFmpegProcessorTests: XCTestCase {
    func testExplicitDensityControlsFFmpegSeekArguments() async throws {
        let factory = try SyntheticVideoFactory()
        let imageURL = factory.directory.appendingPathComponent("fixture.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: image, format: .jpeg)).write(to: imageURL)
        let script = factory.directory.appendingPathComponent("fake-ffmpeg")
        // All paths are relative to the fixture executable, avoiding shell interpolation.
        let source = """
        #!/bin/sh
        base="$(dirname "$0")"
        if [ "$2" = "-i" ]; then
          printf 'Duration: 00:00:08.00' >&2
        else
          printf '%s\n' "$3" >> "$base/seeks"
          for last do :; done
          cp "$base/fixture.jpg" "$last"
        fi
        """
        try Data(source.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let result = try await FFmpegProcessor(executableURL: script).extractFrames(from: imageURL,
            density: .threeSeconds, sessionDirectory: factory.directory, progressCallback: { _, _ in })
        XCTAssertEqual(result.frames.map(\.timestamp), [0, 3, 6])
        let seeks = try String(contentsOf: factory.directory.appendingPathComponent("seeks"))
        XCTAssertEqual(seeks.split(separator: "\n").compactMap { Double($0) }, [0, 3, 6])
    }
    func testDurationParsing() {
        XCTAssertEqual(FFmpegProcessor.parseDuration(fromStderr: "Duration: 00:00:02.50, start: 0"), 2.5)
        XCTAssertEqual(FFmpegProcessor.parseDuration(fromStderr: "Duration: 02:03:04.25"), 7384.25)
        for text in ["", "Duration: N/A", "Duration: xx:yy:zz", "Duration: 00:99:03", "Duration: 00:00:00", "Duration: 00:00:123", "Duration: 00:00:12.3.4", "Duration: 00:00:12oops"] {
            XCTAssertNil(FFmpegProcessor.parseDuration(fromStderr: text))
        }
    }
    func testMissingBinary() async {
        do { _ = try await FFmpegProcessor(executableURL: nil).getVideoDuration(videoURL: URL(fileURLWithPath: "/missing.mov")); XCTFail("Expected error") }
        catch { XCTAssertEqual(error as? VideoProcessingError, .ffmpegNotFound) }
    }
    func testNonexistentBinary() async {
        do {
            _ = try await FFmpegProcessor(executableURL: URL(fileURLWithPath: "/missing-\(UUID())/ffmpeg"))
                .getVideoDuration(videoURL: URL(fileURLWithPath: "/missing.mov"))
            XCTFail("Expected error")
        } catch { XCTAssertEqual(error as? VideoProcessingError, .ffmpegNotFound) }
    }
    func testLargeStderrDoesNotDeadlock() async throws {
        let factory = try SyntheticVideoFactory()
        let script = factory.directory.appendingPathComponent("fake-ffmpeg")
        try Data("#!/bin/sh\n/usr/bin/head -c 131072 /dev/zero >&2\nprintf 'Duration: 00:00:02.50' >&2\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let duration = try await FFmpegProcessor(executableURL: script).getVideoDuration(videoURL: script)
        XCTAssertEqual(duration, 2.5)
    }
    func testTimeoutAndCancellationTerminateProcess() async throws {
        let factory = try SyntheticVideoFactory()
        let script = factory.directory.appendingPathComponent("sleep-ffmpeg")
        try Data("#!/bin/sh\nexec /bin/sleep 30\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let start = Date()
        do {
            _ = try await FFmpegProcessor(executableURL: script, processTimeout: 0.05).getVideoDuration(videoURL: script)
            XCTFail("Expected timeout")
        } catch {
            guard case .ffmpegTimedOut = error as? VideoProcessingError else { return XCTFail("Unexpected error: \(error)") }
        }
        let task = Task { try await FFmpegProcessor(executableURL: script).getVideoDuration(videoURL: script) }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

}

extension FFmpegProcessorTests {
    func testColourTagMapping() {
        for (primaries, transfer, expected) in [
            ("bt709", nil, CGColorSpace.itur_709),
            ("smpte432", "bt709", CGColorSpace.displayP3),
            (" Display P3 ", nil, CGColorSpace.displayP3),
            ("bt2020", "smpte2084", CGColorSpace.itur_2020),
            (nil, "bt709", CGColorSpace.itur_709),
            (nil, "bt2020-10", CGColorSpace.itur_2020),
            (nil, nil, CGColorSpace.sRGB),
            ("unknown", "unknown", CGColorSpace.sRGB)
        ] as [(String?, String?, CFString)] {
            XCTAssertEqual(FFmpegProcessor.colorSpace(colorPrimaries: primaries, colorTransfer: transfer).name, expected)
        }
    }

    func testFFmpegExportProfilesFromProbeTags() async throws {
        let factory = try SyntheticVideoFactory()
        let fixture = factory.directory.appendingPathComponent("fixture.png")
        try XCTUnwrap(ImageUtilities.encodeImageData(cgImage: ImageUtilitiesTests.makeImage(width: 64, height: 32), format: .png)).write(to: fixture)
        let ffmpeg = factory.directory.appendingPathComponent("ffmpeg")
        let ffprobe = factory.directory.appendingPathComponent("ffprobe")
        try Data("""
        #!/bin/sh
        base="$(dirname "$0")"
        for last do :; done
        cp "$base/fixture.png" "$last"
        """.utf8).write(to: ffmpeg)
        try Data("""
        #!/bin/sh
        base="$(dirname "$0")"
        printf '%s\\n' "$@" > "$base/probe-args"
        cat "$base/probe.json"
        """.utf8).write(to: ffprobe)
        for url in [ffmpeg, ffprobe] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let processor = FFmpegProcessor(executableURL: ffmpeg)
        for (tags, profile) in [
            (#"{"color_primaries":"bt709","color_transfer":"bt709"}"#, "Rec. ITU-R BT.709-5"),
            (#"{"color_primaries":"smpte432","color_transfer":"bt709"}"#, "Display P3"),
            (#"{"color_primaries":"bt2020","color_transfer":"bt2020-10"}"#, "Rec. ITU-R BT.2020-1"),
            ("{}", "sRGB IEC61966-2.1"),
            (#"{"color_primaries":"unknown"}"#, "sRGB IEC61966-2.1"),
            ("invalid json", "sRGB IEC61966-2.1")
        ] {
            try Data("{\"streams\":[\(tags)]}".utf8).write(to: factory.directory.appendingPathComponent("probe.json"))
            for format in ExportFormat.allCases {
                let output = factory.directory.appendingPathComponent("export.\(format.fileExtension)")
                try await FrameExporter.exportSingle(videoURL: fixture, timestamp: 0, format: format, to: output, processor: processor)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
                let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
                XCTAssertEqual(properties[kCGImagePropertyProfileName as String] as? String, profile)
                print("FFmpeg \(format.rawValue): \(properties[kCGImagePropertyProfileName as String] ?? "missing")")
            }
        }
        // An absent probe must still produce a tagged, usable still.
        try FileManager.default.removeItem(at: ffprobe)
        let output = factory.directory.appendingPathComponent("no-probe.png")
        try await FrameExporter.exportSingle(videoURL: fixture, timestamp: 0, format: .png, to: output, processor: processor)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(properties[kCGImagePropertyProfileName as String] as? String, "sRGB IEC61966-2.1")
        let arguments = try String(contentsOf: factory.directory.appendingPathComponent("probe-args"))
        XCTAssertTrue(arguments.contains("stream=color_primaries,color_transfer"))
        XCTAssertTrue(arguments.contains("v:0"))
        XCTAssertFalse(arguments.contains("-nostdin"))
    }
}
