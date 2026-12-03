import AppKit

final class NativeGridLayout: NSCollectionViewLayout {
    var geometry = GridGeometry(width: 800, count: 0, zoom: 0)
    override var collectionViewContentSize: NSSize { geometry.contentSize }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        geometry.indices(in: rect).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
    }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < geometry.count else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = geometry.rect(at: indexPath.item)
        return attributes
    }
}

final class NativeGridItem: NSCollectionViewItem {
    override func loadView() { view = GridCardView() }
}

/// A bitmap-backed native cell; no SwiftUI hosting views anywhere in the grid.
final class GridCardView: NSView {
    var frameImage: Frame? { didSet { needsDisplay = true } }
    var picked = false { didSet { needsDisplay = true } }
    var focused = false { didSet { needsDisplay = true } }
    var showTimecode = false { didSet { needsDisplay = true } }
    var gold = NSColor.systemYellow
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.11, alpha: 1)
                : NSColor(calibratedRed: 0.92, green: 0.92, blue: 0.93, alpha: 1)
        }.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        guard let frameImage else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).addClip()
        let image = frameImage.thumbnail
        let scale = min(bounds.width / max(1, image.size.width), bounds.height / max(1, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height), from: .zero,
                   operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        if picked || focused {
            (picked ? gold : NSColor.keyboardFocusIndicatorColor).setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            path.lineWidth = 2
            path.stroke()
        }
        if picked {
            gold.setFill()
            NSBezierPath(ovalIn: CGRect(x: 6, y: 6, width: 22, height: 22)).fill()
            ("✓" as NSString).draw(at: CGPoint(x: 9, y: 6), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 17), .foregroundColor: NSColor.black])
        }
        if showTimecode {
            let text = frameImage.formattedTimestamp as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attributes)
            let rect = CGRect(x: bounds.maxX - size.width - 10, y: bounds.maxY - size.height - 8, width: size.width + 8, height: size.height + 4)
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            text.draw(at: CGPoint(x: rect.minX + 4, y: rect.minY + 2), withAttributes: attributes)
        }
    }
}
