import Foundation

/// Visual transport only: extraction continues while the viewer pauses or scrubs.
public struct TheaterState: Equatable, Sendable {
    public static let displayInterval: TimeInterval = 1.5
    public enum Key { case p, space, left, right, `return` }
    public private(set) var frameCount = 0
    public private(set) var displayedCount = 0
    public private(set) var scrubIndex = 0
    public private(set) var isPaused = false
    public private(set) var isComplete = false
    public init() {}

    public mutating func update(frameCount: Int, complete: Bool = false) {
        self.frameCount = max(0, frameCount)
        isComplete = complete
        // The first frame is visible immediately; extraction never advances playback.
        displayedCount = min(self.frameCount, max(displayedCount, self.frameCount > 0 ? 1 : 0))
        scrubIndex = min(scrubIndex, max(0, displayedCount - 1))
    }
    /// Called only by the independent 1.5-second display clock. Never skip frames
    /// or bank ticks while waiting for extraction or while paused.
    public mutating func tick() {
        guard !isPaused, scrubIndex + 1 < frameCount else { return }
        scrubIndex += 1
        displayedCount = max(displayedCount, scrubIndex + 1)
    }
    public mutating func resume() { isPaused = false }
    public mutating func scrub(by delta: Int) {
        guard displayedCount > 0 else { return }
        isPaused = true
        scrubIndex = min(displayedCount - 1, max(0, scrubIndex + delta))
    }
    /// Returns the shown frame to pick; picking never changes playback state.
    @discardableResult
    public mutating func handle(_ key: Key) -> Int? {
        switch key {
        case .p, .space: return frameCount > 0 ? scrubIndex : nil
        case .left: scrub(by: -1)
        case .right: scrub(by: 1)
        case .return: resume()
        }
        return nil
    }
    /// Keep the inspected frame visible, without revealing extraction ahead.
    public var stripWindow: Range<Int> {
        let end = isPaused ? min(displayedCount, max(12, scrubIndex + 1)) : displayedCount
        return max(0, end - 12)..<end
    }
    public var shouldSettleIntoGrid: Bool {
        isComplete && frameCount > 0 && scrubIndex == frameCount - 1
    }

    /// Average extraction throughput, including analysis time; hide noisy early estimates.
    public func estimatedSecondsRemaining(elapsed: Double, progress: Double) -> Double? {
        guard !isComplete, frameCount > 0, elapsed.isFinite, elapsed >= 30,
              progress.isFinite, progress > 0, progress < 1 else { return nil }
        let estimate = elapsed * (1 - progress) / progress
        return estimate.isFinite ? estimate : nil
    }
}
