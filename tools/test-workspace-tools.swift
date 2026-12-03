import AppKit
import StillMarkerCore

private actor CopyProcessor: VideoProcessing {
    var fail = false
    var wait = false
    var continuation: CheckedContinuation<NSImage, Error>?
    private(set) var timestamps: [Double] = []
    func configure(fail: Bool = false, wait: Bool = false) { self.fail = fail; self.wait = wait }
    func release() { continuation?.resume(returning: Self.image()); continuation = nil }
    nonisolated func adaptiveInterval(forDuration duration: Double) -> Double { 1 }
    func invalidateCache(for videoURL: URL?) async {}
    func getVideoDuration(videoURL: URL) async throws -> Double { 10 }
    func extractFrames(from videoURL: URL, offset: Double, density: ExtractionDensity, sessionDirectory: URL,
                       onFrame: (@Sendable (Frame) -> Void)?,
                       progressCallback: @escaping @Sendable (Double, String) -> Void) async throws -> ExtractionResult {
        fatalError("Copy must not extract a grid")
    }
    func extractSingleFrame(from videoURL: URL, at timestamp: Double) async throws -> NSImage {
        timestamps.append(timestamp)
        if fail { throw VideoProcessingError.frameExtractionFailed("Fixture decode failure") }
        if wait { return try await withCheckedThrowingContinuation { continuation = $0 } }
        return Self.image()
    }
    static func image() -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2048, pixelsHigh: 1024,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let image = NSImage(size: NSSize(width: 2048, height: 1024))
        image.addRepresentation(rep)
        return image
    }
}

@main struct WorkspaceToolTests {
    @MainActor static func settle(_ condition: () -> Bool) async throws {
        for _ in 0..<2000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        fatalError("Timed out")
    }
    @MainActor static func main() async throws {
        let processor = CopyProcessor()
        let frame = Frame(timestamp: 2.125, thumbnail: NSImage(size: NSSize(width: 12, height: 8)))
        let url = URL(fileURLWithPath: "/fixture.mov")
        var writes: [FramePasteboardData] = []
        let coordinator = ResultsExportCoordinator(processor: processor, writeClipboard: { writes.append($0); return true })
        coordinator.copy(videoURL: url, frame: frame)
        try await settle { !coordinator.isExporting }
        precondition(coordinator.message == "Copied" && writes.count == 1)
        for data in [writes[0].tiff, writes[0].png] {
            let rep = NSBitmapImageRep(data: data)!
            precondition(rep.pixelsWide == 2048 && rep.pixelsHigh == 1024)
        }
        let timestamps = await processor.timestamps
        precondition(timestamps == [2.125])
        print("PASS copy uses refined timestamp and full-source TIFF + PNG (memory sink)")
        coordinator.cancel()
        await processor.configure(fail: true)
        coordinator.copy(videoURL: url, frame: frame)
        try await settle { !coordinator.isExporting }
        precondition(coordinator.message?.contains("Copy failed") == true && writes.count == 1)
        print("PASS decode failure surfaces notice without clipboard write")
        await processor.configure(wait: true)
        coordinator.copy(videoURL: url, frame: frame)
        while await processor.continuation == nil { await Task.yield() }
        coordinator.cancel()
        await processor.release()
        for _ in 0..<100 { await Task.yield() }
        precondition(writes.count == 1 && !coordinator.isExporting)
        print("PASS cancelled copy rejects late decoder completion")
        let refused = ResultsExportCoordinator(processor: CopyProcessor(), writeClipboard: { _ in false })
        refused.copy(videoURL: url, frame: frame)
        try await settle { !refused.isExporting }
        precondition(refused.message == "Could not copy frame")
        print("PASS clipboard rejection surfaces notice")
        print("Workspace tool tests: 4 passed")
    }
}
