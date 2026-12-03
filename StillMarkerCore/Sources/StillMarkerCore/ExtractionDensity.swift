import Foundation

/// Auto retains Sprint 1's adaptive schedule and 600-preview safety limit.
public enum ExtractionDensity: String, CaseIterable, Codable, Sendable {
    case auto, oneSecond, twoSeconds, threeSeconds, fiveSeconds, tenSeconds

    public func interval(forDuration duration: Double) -> Double {
        switch self {
        case .auto: return FrameSchedule.adaptiveInterval(forDuration: duration)
        case .oneSecond: return 1
        case .twoSeconds: return 2
        case .threeSeconds: return 3
        case .fiveSeconds: return 5
        case .tenSeconds: return 10
        }
    }

    /// Nearest replacement, inclusive 0.5-second boundary; stable ties choose the
    /// first frame. Several old picks mapping to one frame become one pick.
    public static func retainedPicks(timestamps: [Double], in frames: [Frame]) -> [Frame] {
        var used = Set<UUID>()
        return timestamps.filter(\.isFinite).compactMap { timestamp in
            guard let frame = frames.filter({ $0.timestamp.isFinite && abs($0.timestamp - timestamp) <= 0.5 })
                .min(by: { abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp) }),
                used.insert(frame.id).inserted else { return nil }
            return frame
        }
    }
}
