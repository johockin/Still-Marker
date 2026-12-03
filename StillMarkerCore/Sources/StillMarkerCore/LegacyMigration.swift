import Foundation
import Darwin

/// Copies the old sandbox's data; never writes to the legacy container.
public enum LegacyMigration {
    public static let markerName = ".still-marker-migrated"

    public static func legacyLibrary() -> URL? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Containers/com.johnnyhockin.stillmarker/Data/Library")
    }

    public static func run(source: URL, destination: URL, preferences: URL,
                           defaults: UserDefaults = .standard,
                           read: (URL) throws -> Data = { try Data(contentsOf: $0) },
                           log: (String) -> Void = { NSLog("Deadpan migration: %@", $0) }) {
        let fm = FileManager.default
        let marker = destination.appendingPathComponent(markerName)
        guard !fm.fileExists(atPath: marker.path),
              !fm.fileExists(atPath: destination.appendingPathComponent("session.json").path) else { return }
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            // Stage the whole tree before publishing any session, including hidden files.
            let staging = destination.appendingPathComponent(".migration-" + UUID().uuidString)
            defer { try? fm.removeItem(at: staging) }
            do {
                try fm.copyItem(at: source, to: staging)
                let children = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
                    .sorted { $0.lastPathComponent != "session.json" && $1.lastPathComponent == "session.json" }
                for child in children {
                    try fm.moveItem(at: child, to: destination.appendingPathComponent(child.lastPathComponent))
                }
            } catch {
                log("Session copy failed: \(error.localizedDescription)")
            }
            do {
                let data = try read(preferences)
                if let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                    for (key, value) in values where defaults.object(forKey: key) == nil {
                        defaults.set(value, forKey: key)
                    }
                }
            } catch { log("Preferences import failed: \(error.localizedDescription)") }
            try Data("Migration attempted\n".utf8).write(to: marker, options: .atomic)
        } catch { log("Migration unavailable: \(error.localizedDescription)") }
    }
}
