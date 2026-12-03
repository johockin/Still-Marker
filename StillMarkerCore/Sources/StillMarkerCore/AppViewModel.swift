import AppKit
import Combine
import Foundation

public enum AppState: Equatable, Sendable { case upload, processing, results }

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public var theater = TheaterState()
    public private(set) var extractionStartedAt = Date()
    @Published public var state: AppState = .upload
    @Published public var selectedVideoURL: URL?
    @Published public var extractedFrames: [Frame] = []
    @Published public var videoDuration = 0.0
    @Published public var extractionDensity: ExtractionDensity = .auto
    @Published public private(set) var isReextracting = false
    @Published public var extractionInterval = 0.0
    @Published public var processingProgress = 0.0
    @Published public var processingMessage = ""
    @Published public var theatricalPicks: [Frame] = []
    @Published public var isExtractionComplete = false
    @Published public var skippedFrameCount = 0
    @Published public var errorBannerMessage: String?
    @Published public var bannerMessage: String?
    @Published public var lastBackendUsed: VideoBackend?
    public let sessionStore: SessionStore
    public var pendingRestore: PersistedSession?
    public private(set) var activeSessionDirectory: URL?
    public private(set) var activeGeneration: UInt64 = 0

    private let processor: any VideoProcessing
    private let tempStore: TempFrameStore
    private var reextractionTask: Task<ExtractionResult, Error>?
    private var processingTask: Task<Void, Never>?
    private var securityScopedURL: URL?
    private var cachedBookmark: Data?
    private var cachedBookmarkPath: String?

    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastUptime: UInt64 = 0
        private let minIntervalNanos: UInt64 = 100_000_000 // ~10 Hz
        func shouldEmit(progress: Double) -> Bool {
            if progress <= 0 || progress >= 1 { return true }
            let now = DispatchTime.now().uptimeNanoseconds
            lock.lock()
            defer { lock.unlock() }
            if now &- lastUptime >= minIntervalNanos {
                lastUptime = now
                return true
            }
            return false
        }
    }

    public init(processor: any VideoProcessing = VideoProcessor.shared,
                sessionStore: SessionStore = SessionStore(), tempStore: TempFrameStore = .shared) {
        self.processor = processor
        self.sessionStore = sessionStore
        self.tempStore = tempStore
    }

    /// Old-identity bookmarks may be stale or denied. Keep the record for re-picking.
    public func restoreSession(resolve: (Data) throws -> URL? = { data in
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        return stale ? nil : url
    }) {
        guard let saved = sessionStore.load() else { return }
        if let bookmark = saved.videoBookmark,
           let url = try? resolve(bookmark) {
            var located = saved
            located.videoPath = url.path
            sessionStore.save(located)
            startProcessing(videoURL: url, isSecurityScoped: true)
        } else {
            pendingRestore = saved
            bannerMessage = "Deadpan kept your picks. Choose \(URL(fileURLWithPath: saved.videoPath).lastPathComponent) again to restore them."
        }
    }

    /// For picker URLs, acquires security scope and retains it through preview/export.
    /// Only a successful acquisition is balanced during cleanup.
    public func startProcessing(videoURL: URL, isSecurityScoped: Bool = false) {
        stopActiveWork()
        clearPresentation()
        selectedVideoURL = videoURL
        if isSecurityScoped, videoURL.startAccessingSecurityScopedResource() {
            securityScopedURL = videoURL
        }
        let generation = activeGeneration
        let density = extractionDensity
        do {
            let directory = try tempStore.makeSessionDirectory()
            activeSessionDirectory = directory
            state = .processing
            extractionStartedAt = Date()
            processingMessage = "Analyzing video..."
            if let saved = sessionStore.load(), saved.videoPath == videoURL.path {
                pendingRestore = saved
                cachedBookmark = (try? videoURL.bookmarkData(options: .withSecurityScope,
                    includingResourceValuesForKeys: nil, relativeTo: nil)) ?? saved.videoBookmark
                cachedBookmarkPath = videoURL.path
            } else {
                cachedBookmark = try? videoURL.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                cachedBookmarkPath = videoURL.path
                persistSession(pickTimestamps: [], pickSourceIndices: [], viewMode: "grid", frameIndex: 0,
                               format: ExportFormat.png.rawValue)
            }
            processingTask = Task { [weak self] in
                guard let self else { return }
                await self.processVideo(videoURL, directory: directory, generation: generation, density: density)
            }
        } catch {
            releaseSecurityScope()
            state = .upload
            errorBannerMessage = error.localizedDescription
        }
    }

    /// Atomically replace the current grid. The caller supplies its current (possibly
    /// nudged) picks and replaces them with the returned picks. Failure keeps old results.
    public func reextractFrames(density: ExtractionDensity, picks: [Frame]) async throws -> [Frame] {
        guard isExtractionComplete, !isReextracting, let url = selectedVideoURL else {
            throw VideoProcessingError.frameExtractionFailed("No completed extraction available")
        }
        let directory = try tempStore.makeSessionDirectory()
        let generation = activeGeneration
        let oldDirectory = activeSessionDirectory
        isReextracting = true
        let task = Task { [processor] in
            try await processor.extractFrames(from: url, offset: 0, density: density,
                sessionDirectory: directory, onFrame: nil, progressCallback: { _, _ in })
        }
        reextractionTask = task
        var committed = false
        defer {
            if !committed { tempStore.cleanupSessionDirectory(directory) }
            if generation == activeGeneration {
                isReextracting = false
                reextractionTask = nil
            }
        }
        let result = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        guard isCurrent(generation) else { throw CancellationError() }
        guard !result.frames.isEmpty else { throw VideoProcessingError.noFramesExtracted }
        var used = Set<Int>()
        var retained: [Frame] = []
        for pick in picks where pick.timestamp.isFinite {
            let nearest = result.frames.indices.filter {
                result.frames[$0].timestamp.isFinite && abs(result.frames[$0].timestamp - pick.timestamp) <= 0.5
            }.min { abs(result.frames[$0].timestamp - pick.timestamp) < abs(result.frames[$1].timestamp - pick.timestamp) }
            if let index = nearest, used.insert(index).inserted {
                let source = result.frames[index]
                retained.append(Frame(id: source.id, timestamp: pick.timestamp,
                                      thumbnail: source.thumbnail, fullImageURL: source.fullImageURL))
            }
        }
        extractedFrames = result.frames
        activeSessionDirectory = directory
        extractionDensity = density
        extractionInterval = density.interval(forDuration: videoDuration)
        skippedFrameCount = result.skippedCount
        lastBackendUsed = result.backend
        theatricalPicks = retained
        let saved = sessionStore.load()
        persistSession(pickTimestamps: retained.map(\.timestamp), pickSourceIndices: retained.map { pick in
            result.frames.firstIndex(where: { $0.id == pick.id }) ?? -1
        }, viewMode: saved?.lastViewMode ?? "grid", frameIndex: 0,
           format: saved?.selectedExportFormat ?? ExportFormat.png.rawValue)
        pendingRestore = sessionStore.load()
        committed = true
        if let oldDirectory { tempStore.cleanupSessionDirectory(oldDirectory) }
        return retained
    }

    public func cancelProcessing() {
        stopActiveWork()
        clearPresentation()
        bannerMessage = "Extraction cancelled"
    }

    public func resetToUpload() {
        stopActiveWork()
        clearPresentation()
        sessionStore.clear()
    }

    public func cleanupTempFiles() { stopActiveWork() }

    private func stopActiveWork() {
        activeGeneration &+= 1
        reextractionTask?.cancel()
        reextractionTask = nil
        isReextracting = false
        processingTask?.cancel()
        processingTask = nil
        if let directory = activeSessionDirectory { tempStore.cleanupSessionDirectory(directory) }
        activeSessionDirectory = nil
        releaseSecurityScope()
    }

    private func releaseSecurityScope() {
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
        cachedBookmark = nil
        cachedBookmarkPath = nil
    }

    private func clearPresentation() {
        state = .upload
        selectedVideoURL = nil
        extractedFrames = []
        videoDuration = 0
        extractionInterval = 0
        processingProgress = 0
        processingMessage = ""
        pendingRestore = nil
        theatricalPicks = []
        theater = TheaterState()
        isExtractionComplete = false
        skippedFrameCount = 0
        lastBackendUsed = nil
        errorBannerMessage = nil
        bannerMessage = nil
    }

    private func isCurrent(_ generation: UInt64) -> Bool {
        generation == activeGeneration && !Task.isCancelled
    }

    private func processVideo(_ url: URL, directory: URL, generation: UInt64, density: ExtractionDensity) async {
        // A cancelled decoder may finish a write after immediate cleanup. Sweep its own
        // directory once more when it unwinds, never the newer generation's directory.
        defer {
            if generation != activeGeneration { tempStore.cleanupSessionDirectory(directory) }
        }
        do {
            await processor.invalidateCache(for: url)
            try Task.checkCancellation()
            let duration = try await processor.getVideoDuration(videoURL: url)
            guard isCurrent(generation) else { return }
            guard duration.isFinite, duration > 0 else {
                throw VideoProcessingError.invalidDuration(url.lastPathComponent)
            }
            videoDuration = duration
            extractionInterval = density.interval(forDuration: duration)
            let progressThrottle = ProgressThrottle()
            let result = try await processor.extractFrames(
                from: url, offset: 0, density: density, sessionDirectory: directory,
                onFrame: { [weak self] frame in
                    guard !Task.isCancelled else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrent(generation), !self.isExtractionComplete else { return }
                        if !self.extractedFrames.contains(where: { $0.id == frame.id }) {
                            self.extractedFrames.append(frame)
                            self.theater.update(frameCount: self.extractedFrames.count)
                        }
                    }
                }, progressCallback: { [weak self] progress, message in
                    guard !Task.isCancelled, progressThrottle.shouldEmit(progress: progress) else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrent(generation), !self.isExtractionComplete else { return }
                        self.processingProgress = progress.isFinite ? min(1, max(0, progress)) : 0
                        self.processingMessage = message
                    }
                })
            guard isCurrent(generation) else { return }
            guard !result.frames.isEmpty else { throw VideoProcessingError.noFramesExtracted }
            extractedFrames = result.frames
            skippedFrameCount = result.skippedCount
            lastBackendUsed = result.backend
            processingProgress = 1
            isExtractionComplete = true
            theater.update(frameCount: extractedFrames.count, complete: true)
            if theater.shouldSettleIntoGrid { state = .results }
            processingTask = nil
        } catch {
            guard isCurrent(generation) else { return }
            if error is CancellationError {
                cancelProcessing()
                return
            }
            stopActiveWork()
            clearPresentation()
            errorBannerMessage = error.localizedDescription
            if let saved = sessionStore.load(), saved.videoPath == url.path {
                pendingRestore = saved
                errorBannerMessage = "Deadpan could not reopen this video. Choose \(url.lastPathComponent) again; your picks are kept. \(error.localizedDescription)"
            }
        }
    }

    public func advanceTheater() {
        guard state == .processing else { return }
        theater.tick()
        if theater.shouldSettleIntoGrid { state = .results }
    }

    public func persistSession(pickTimestamps: [Double], pickSourceIndices: [Int], viewMode: String,
                               frameIndex: Int, format: String) {
        guard let url = selectedVideoURL else { return }
        if cachedBookmarkPath != url.path {
            let existing = sessionStore.load()
            cachedBookmark = existing?.videoPath == url.path
                ? existing?.videoBookmark
                : (try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil))
            cachedBookmarkPath = url.path
        }
        sessionStore.save(PersistedSession(videoPath: url.path,
            videoBookmark: cachedBookmark,
            pickTimestamps: pickTimestamps, pickSourceIndices: pickSourceIndices, lastViewMode: viewMode,
            lastFrameIndex: frameIndex, selectedExportFormat: format))
    }

    public func consumePendingRestore() -> PersistedSession? {
        defer { pendingRestore = nil }
        return pendingRestore
    }

    public func consumeTheatricalPicks() -> [Frame] {
        defer { theatricalPicks = [] }
        return theatricalPicks
    }

    public func addTheatricalPick(_ frame: Frame) {
        guard !theatricalPicks.contains(where: { abs($0.timestamp - frame.timestamp) < 0.01 }) else { return }
        theatricalPicks.append(frame)
        // A theater pick must not erase picks or export preferences queued for restore.
        let saved = pendingRestore
        var timestamps = saved?.pickTimestamps ?? []
        var indices = saved?.pickSourceIndices ?? []
        for pick in theatricalPicks where !timestamps.contains(where: { abs($0 - pick.timestamp) < 0.01 }) {
            timestamps.append(pick.timestamp)
            indices.append(extractedFrames.firstIndex(where: { abs($0.timestamp - pick.timestamp) < 0.01 }) ?? -1)
        }
        persistSession(pickTimestamps: timestamps, pickSourceIndices: indices,
                       viewMode: "grid", frameIndex: 0,
                       format: saved?.selectedExportFormat ?? ExportFormat.png.rawValue)
    }
}
