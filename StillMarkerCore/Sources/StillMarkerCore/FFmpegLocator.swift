import Foundation

public enum CPUArch: Sendable, Hashable { case arm64, x86_64 }
public enum FFmpegLocator {
    public static var hostArchitecture: CPUArch {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
    public static func binaryArchitectures(at url: URL) -> Set<CPUArch> {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 65536), data.count >= 8 else { return [] }
        let bytes = [UInt8](data)
        func word(_ offset: Int, little: Bool = false) -> UInt32? {
            guard offset >= 0, offset <= bytes.count - 4 else { return nil }
            let value = bytes[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return little ? value.byteSwapped : value
        }
        func arch(_ value: UInt32?) -> CPUArch? {
            switch value { case 0x0100000c: return .arm64; case 0x01000007: return .x86_64; default: return nil }
        }
        switch word(0) {
        case 0xfeedfacf, 0xcffaedfe:
            return arch(word(4, little: word(0) == 0xcffaedfe)).map { [$0] } ?? []
        case 0xcafebabe, 0xbebafeca, 0xcafebabf, 0xbfbafeca:
            let little = word(0) == 0xbebafeca || word(0) == 0xbfbafeca
            let stride = word(0) == 0xcafebabf || word(0) == 0xbfbafeca ? 32 : 20
            guard let count = word(4, little: little), count > 0,
                  Int(count) <= (bytes.count - 8) / stride else { return [] }
            return Set((0..<Int(count)).compactMap { arch(word(8 + $0 * stride, little: little)) })
        default: return []
        }
    }
    public static func resolve(explicitPath: String? = nil, bundle: Bundle = .main,
                               environment: [String: String] = ProcessInfo.processInfo.environment,
                               searchPaths: [String] = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"],
                               rosettaAvailable: Bool = FileManager.default.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta"),
                               hostArch: CPUArch = hostArchitecture) -> URL? {
        func usable(_ path: String, nativeOnly: Bool) -> URL? {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
            let architectures = binaryArchitectures(at: url)
            if architectures.contains(hostArch) { return url }
            if !nativeOnly, hostArch == .arm64, rosettaAvailable, architectures.contains(.x86_64) { return url }
            return nil
        }
        for path in [explicitPath, environment["STILL_MARKER_FFMPEG_PATH"]].compactMap({ $0 }) {
            if let url = usable(path, nativeOnly: false) { return url }
        }
        let bundled = bundle.url(forResource: "ffmpeg", withExtension: nil)
        if let path = bundled?.path, let url = usable(path, nativeOnly: true) { return url }
        let pathEntries = (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/ffmpeg" }
        for path in searchPaths + pathEntries {
            if let url = usable(path, nativeOnly: true) { return url }
        }
        if let path = bundled?.path { return usable(path, nativeOnly: false) }
        return nil
    }
}
