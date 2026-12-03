import Foundation

public struct PersistedSession: Codable, Equatable, Sendable {
    public var videoPath: String
    public var videoBookmark: Data?
    public var pickTimestamps: [Double]
    public var pickSourceIndices: [Int]
    public var lastViewMode: String
    public var lastFrameIndex: Int
    public var selectedExportFormat: String
    public var savedAt: Date

    public init(videoPath: String, videoBookmark: Data? = nil, pickTimestamps: [Double],
                pickSourceIndices: [Int], lastViewMode: String, lastFrameIndex: Int,
                selectedExportFormat: String, savedAt: Date = Date()) {
        self.videoPath = videoPath
        self.videoBookmark = videoBookmark
        self.pickTimestamps = pickTimestamps
        self.pickSourceIndices = pickSourceIndices
        self.lastViewMode = lastViewMode
        self.lastFrameIndex = lastFrameIndex
        self.selectedExportFormat = selectedExportFormat
        self.savedAt = savedAt
    }
}

/// Serialization and disk operations share a lock; writes replace the record atomically.
public final class SessionStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        if fileURL == nil, let legacy = LegacyMigration.legacyLibrary() {
            LegacyMigration.run(source: legacy.appendingPathComponent("Application Support/Still Marker"),
                destination: support.appendingPathComponent("Deadpan"),
                preferences: legacy.appendingPathComponent("Preferences/com.johnnyhockin.stillmarker.plist"))
        }
        self.fileURL = fileURL ?? support.appendingPathComponent("Deadpan/session.json")
    }

    public func save(_ session: PersistedSession) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let data = try JSONEncoder().encode(session)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Persistence is best-effort; an unwritable record must not interrupt extraction.
            NSLog("Deadpan session save failed: %@", error.localizedDescription)
        }
    }

    public func load() -> PersistedSession? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(PersistedSession.self, from: data)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    public static func matchRestoredPicks(saved: PersistedSession, in frames: [Frame], tolerance: Double = 1.5)
        -> (frames: [Frame], sourceIndices: Set<Int>) {
        guard tolerance.isFinite, tolerance >= 0 else { return ([], []) }
        var indices = Set<Int>()
        var picks: [Frame] = []
        for (position, timestamp) in saved.pickTimestamps.enumerated() where timestamp.isFinite {
            var match: Int?
            if saved.pickSourceIndices.indices.contains(position) {
                let hint = saved.pickSourceIndices[position]
                if frames.indices.contains(hint), abs(frames[hint].timestamp - timestamp) < min(0.5, tolerance) {
                    match = hint
                }
            }
            if match == nil {
                match = frames.indices.filter { frames[$0].timestamp.isFinite && abs(frames[$0].timestamp - timestamp) < tolerance }
                    .min { abs(frames[$0].timestamp - timestamp) < abs(frames[$1].timestamp - timestamp) }
            }
            if let index = match, indices.insert(index).inserted {
                let source = frames[index]
                // Retain source identity for grid selection, and the saved nudge for export.
                picks.append(Frame(id: source.id, timestamp: timestamp, thumbnail: source.thumbnail,
                                   fullImageURL: source.fullImageURL))
            }
        }
        return (picks, indices)
    }
}
