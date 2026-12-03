import Foundation

/// Visual transport only: extraction continues while the viewer pauses or scrubs.
public struct TheaterState: Equatable, Sendable {
    public private(set) var frameCount = 0
    public private(set) var scrubIndex = 0
    public private(set) var isPaused = false
    public private(set) var isComplete = false
    public init() {}

    public mutating func update(frameCount: Int, complete: Bool = false) {
        self.frameCount = max(0, frameCount)
        isComplete = complete
        scrubIndex = isPaused ? min(scrubIndex, max(0, self.frameCount - 1)) : max(0, self.frameCount - 1)
    }
    public mutating func togglePause() {
        isPaused.toggle()
        if !isPaused { scrubIndex = max(0, frameCount - 1) }
    }
    public mutating func scrub(by delta: Int) {
        guard frameCount > 0 else { return }
        isPaused = true
        scrubIndex = min(frameCount - 1, max(0, scrubIndex + delta))
    }
    /// Follow the live edge normally; keep the inspected frame in the strip when paused.
    public var stripWindow: Range<Int> {
        let end = isPaused ? min(frameCount, max(12, scrubIndex + 1)) : frameCount
        return max(0, end - 12)..<end
    }
    public var shouldSettleIntoGrid: Bool { isComplete && frameCount > 0 }

    /// Average extraction throughput, including analysis time; hide noisy early estimates.
    public func estimatedSecondsRemaining(elapsed: Double, progress: Double) -> Double? {
        guard !isComplete, frameCount > 0, elapsed.isFinite, elapsed >= 30,
              progress.isFinite, progress > 0, progress < 1 else { return nil }
        let estimate = elapsed * (1 - progress) / progress
        return estimate.isFinite ? estimate : nil
    }
}
