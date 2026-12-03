import Foundation

/// One geometry model for native layout, navigation, and headless verification.
public struct GridGeometry: Equatable {
    public let columns: Int
    public let itemSize: CGSize
    public let count: Int
    public let width: CGFloat
    public static let gap: CGFloat = 6
    public init(width: CGFloat, count: Int, zoom: Double) {
        self.width = max(1, width)
        self.count = max(0, count)
        let available = max(1, width - 80)
        let minimum = ResultsPresentation.thumbnailSize(frameCount: count, zoom: zoom)
        columns = max(1, Int((available + 6) / (minimum + 6)))
        let size = min(360, (available - CGFloat(columns - 1) * 6) / CGFloat(columns))
        itemSize = CGSize(width: size, height: size * 9 / 16)
    }
    public var contentHeight: CGFloat {
        let rows = (count + columns - 1) / columns
        return 48 + CGFloat(rows) * (itemSize.height + 6) - (rows > 0 ? 6 : 0)
    }
    public func index(at point: CGPoint) -> Int? {
        guard count > 0, point.y >= 24 else { return nil }
        let start = rect(at: 0).minX
        guard point.x >= start else { return nil }
        let column = Int((point.x - start) / (itemSize.width + 6))
        let row = Int((point.y - 24) / (itemSize.height + 6))
        let index = row * columns + column
        guard column < columns, index < count, rect(at: index).contains(point) else { return nil }
        return index
    }
    public func rect(at index: Int) -> CGRect {
        let used = CGFloat(columns) * (itemSize.width + 6) - 6
        return CGRect(x: (width - used) / 2 + CGFloat(index % columns) * (itemSize.width + 6),
                      y: 24 + CGFloat(index / columns) * (itemSize.height + 6),
                      width: itemSize.width, height: itemSize.height)
    }
}

/// Only actual user movement may re-engage follow. Layout/append notifications cannot.
public struct GridFollowState {
    public private(set) var following = true
    public private(set) var interacting = false
    public init() {}
    public mutating func beginInteraction() { following = false; interacting = true }
    public mutating func userMoved(offset: CGFloat, bottom: CGFloat) {
        following = bottom - offset <= 2
    }
    public mutating func endInteraction() { interacting = false }
    public mutating func reveal() { following = false }
    public func nextOffset(current: CGFloat, bottom: CGFloat, elapsed: Double) -> CGFloat {
        guard following, !interacting else { return current }
        let distance = max(0, bottom - current)
        if distance < 0.25 { return bottom }
        return current + distance * (1 - exp(-min(0.05, elapsed) * 10))
    }
}
