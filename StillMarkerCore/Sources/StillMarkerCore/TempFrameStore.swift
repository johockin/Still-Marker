import Foundation

public final class TempFrameStore: @unchecked Sendable {
    public static let shared = TempFrameStore()
    public let baseDirectory: URL
    private var root: URL { baseDirectory.appendingPathComponent("StillMarker", isDirectory: true) }

    public init(baseDirectory: URL = FileManager.default.temporaryDirectory) {
        self.baseDirectory = baseDirectory.standardizedFileURL
    }
    public func makeSessionDirectory() throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    public func frameFileURL(in sessionDirectory: URL, frameID: UUID, fileExtension: String = "jpg") -> URL {
        let ext = fileExtension.filter { $0.isLetter || $0.isNumber }
        return sessionDirectory.appendingPathComponent("frame_\(frameID.uuidString).\(ext.isEmpty ? "jpg" : ext)")
    }
    public func cleanupSessionDirectory(_ url: URL) {
        guard isOwnedSession(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    public func sweepStaleSessions(olderThan age: TimeInterval = 3600, excluding activeDirectory: URL? = nil) {
        guard age.isFinite, age >= 0 else { return }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let directories = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        for directory in directories {
            guard directory.standardizedFileURL != activeDirectory?.standardizedFileURL,
                  isOwnedSession(directory),
                  let values = try? directory.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, Date().timeIntervalSince(modified) > age else { continue }
            cleanupSessionDirectory(directory)
        }
    }
    private func isOwnedSession(_ url: URL) -> Bool {
        url.isFileURL && UUID(uuidString: url.lastPathComponent) != nil &&
            url.standardizedFileURL.deletingLastPathComponent() == root.standardizedFileURL &&
            url.resolvingSymlinksInPath().deletingLastPathComponent() == root.resolvingSymlinksInPath()
    }
}
