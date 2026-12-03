import Foundation

/// Injectable defaults keep tests and fixture renders away from the user's preferences.
public struct WindowPreferences {
    private let defaults: UserDefaults
    public static let legendKey = "keyboardLegendDismissed"
    private let frameKey = "mainWindowFrame"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var showsLegend: Bool { !defaults.bool(forKey: Self.legendKey) }
    public func dismissLegend() { defaults.set(true, forKey: Self.legendKey) }
    public func save(_ frame: CGRect) {
        guard Self.valid(frame) else { return }
        defaults.set([frame.origin.x, frame.origin.y, frame.width, frame.height], forKey: frameKey)
    }
    public func restoredFrame(displays: [CGRect]) -> CGRect? {
        let screens = displays.filter(Self.valid)
        guard let primary = screens.first else { return nil }
        let values = defaults.array(forKey: frameKey) as? [Double]
        let saved: CGRect? = values.flatMap { v in
            guard v.count == 4 else { return nil }
            let rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
            return Self.valid(rect) ? rect : nil
        }
        guard let saved else {
            return primary.insetBy(dx: primary.width * 0.075, dy: primary.height * 0.075)
        }
        let screen = screens.max { a, b in Self.overlap(saved, a) < Self.overlap(saved, b) } ?? primary
        let target = Self.overlap(saved, screen) > 0 ? screen : primary
        let width = min(target.width, max(800, saved.width))
        let height = min(target.height, max(600, saved.height))
        return CGRect(x: min(max(saved.minX, target.minX), target.maxX - width),
                      y: min(max(saved.minY, target.minY), target.maxY - height), width: width, height: height)
    }
    private static func valid(_ r: CGRect) -> Bool {
        [r.origin.x, r.origin.y, r.width, r.height].allSatisfy(\.isFinite) && r.width > 0 && r.height > 0
    }
    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }
}
