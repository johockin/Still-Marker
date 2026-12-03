import Foundation

/// Fixed densities keep the existing 600-frame safety cap.
public enum ExtractionDensity: Int, CaseIterable, Codable, Sendable {
    case auto = 0, oneSecond = 1, twoSeconds = 2, threeSeconds = 3, fiveSeconds = 5, tenSeconds = 10

    public func interval(forDuration duration: Double) -> Double {
        self == .auto ? FrameSchedule.adaptiveInterval(forDuration: duration) : Double(rawValue)
    }
}

public enum FrameSchedule {
    public static func adaptiveInterval(forDuration duration: Double) -> Double {
        switch duration {
        case ..<60: return 1
        case ..<300: return 2
        case ..<1800: return 5
        case ..<5400: return 10
        default: return 15
        }
    }
    public static func timestamps(duration: Double, offset: Double = 0,
                                  interval: Double? = nil, maxFrames: Int = 600) -> [Double] {
        let step = interval ?? adaptiveInterval(forDuration: duration)
        guard duration.isFinite, duration > 0, step.isFinite, step > 0,
              offset.isFinite, maxFrames > 0 else { return [] }
        let start = max(0, offset)
        guard start < duration else { return [] }
        // Bounded iteration avoids integer conversion overflow on enormous durations.
        return (0..<min(maxFrames, 600)).lazy.map { start + Double($0) * step }
            .prefix(while: { $0.isFinite && $0 < duration }).map { $0 }
    }
}
