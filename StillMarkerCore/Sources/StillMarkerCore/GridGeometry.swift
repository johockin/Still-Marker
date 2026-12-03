import Foundation

/// Shared by the collection layout, keyboard navigation, and headless tests.
public struct GridGeometry: Equatable {
    public let count: Int
    public let width: CGFloat
    public let columns: Int
    public let cellSize: CGSize
    public static let gap: CGFloat = 6
    public init(width: CGFloat, count: Int, zoom: Double) {
        self.width = max(1, width)
        self.count = max(0, count)
        let available = max(1, self.width - 80)
        let minimum = ResultsPresentation.thumbnailSize(frameCount: count, zoom: zoom)
        columns = max(1, Int((available + Self.gap) / (minimum + Self.gap)))
        let cellWidth = min(360, (available - CGFloat(columns - 1) * Self.gap) / CGFloat(columns))
        cellSize = CGSize(width: cellWidth, height: cellWidth * 9 / 16)
    }
    public var contentSize: CGSize {
        let rows = (count + columns - 1) / columns
        return CGSize(width: width, height: 48 + CGFloat(rows) * (cellSize.height + Self.gap) - (rows > 0 ? Self.gap : 0))
    }
    public func rect(at index: Int) -> CGRect {
        CGRect(x: 40 + CGFloat(index % columns) * (cellSize.width + Self.gap),
               y: 24 + CGFloat(index / columns) * (cellSize.height + Self.gap),
               width: cellSize.width, height: cellSize.height)
    }
    public func indices(in rect: CGRect) -> Range<Int> {
        let stride = cellSize.height + Self.gap
        let first = max(0, Int(floor((rect.minY - 24) / stride))) * columns
        let end = max(0, Int(ceil((rect.maxY - 24) / stride))) * columns
        return min(count, first)..<min(count, max(first, end))
    }
}

/// Only human scrolling can re-arm following. Layout/append notifications cannot.
public struct GridFollowState {
    public private(set) var isFollowing = true
    public private(set) var isInteracting = false
    public init() {}
    public mutating func beginManualScroll() { isFollowing = false; isInteracting = true }
    public mutating func endManualScroll(offset: CGFloat, bottom: CGFloat) {
        isInteracting = false
        isFollowing = offset >= bottom - 2
    }
    public mutating func revealFrame() { isFollowing = false }
    /// Frame-rate independent easing; subpixel steps converge without row-anchor jumps.
    public static func nextOffset(current: CGFloat, target: CGFloat, elapsed: Double) -> CGFloat {
        let distance = target - current
        if abs(distance) < 0.5 { return target }
        return current + distance * (1 - exp(-max(0, min(elapsed, 1.0 / 15)) * 12))
    }
    public func target(bottom: CGFloat, extracting: Bool) -> CGFloat? {
        extracting && isFollowing && !isInteracting ? max(0, bottom) : nil
    }
}
