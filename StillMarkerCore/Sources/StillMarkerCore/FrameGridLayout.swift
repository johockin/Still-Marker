import AppKit

@MainActor final class FrameGridLayout: NSCollectionViewLayout {
    var geometry = GridGeometry(width: 800, count: 0, zoom: 0)
    override var collectionViewContentSize: NSSize {
        CGSize(width: geometry.width, height: geometry.contentHeight)
    }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = geometry.rect(at: indexPath.item)
        return attributes
    }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let stride = geometry.itemSize.height + 6
        let first = max(0, Int(floor((rect.minY - 24) / stride))) * geometry.columns
        let last = min(collectionView?.numberOfItems(inSection: 0) ?? 0,
                       max(0, Int(ceil((rect.maxY - 24) / stride)) + 1) * geometry.columns)
        guard first < last else { return [] }
        return (first..<last).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
    }
}

@MainActor final class GridFrameItem: NSCollectionViewItem {
    let card = GridFrameCard()
    override func loadView() { view = card }
    override func prepareForReuse() { super.prepareForReuse(); card.frameModel = nil }
}

@MainActor final class GridFrameCard: NSView {
    var frameModel: Frame?
    var picked = false
    var focused = false
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil } // Collection owns stable hover/click geometry.
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 1).setFill(); bounds.fill()
        guard let frameModel else { return }
        let image = frameModel.thumbnail
        let scale = min(bounds.width / max(1, image.size.width), bounds.height / max(1, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                              width: size.width, height: size.height), from: .zero, operation: .sourceOver,
                   fraction: 1, respectFlipped: true, hints: nil)
        if picked || focused {
            (picked ? NSColor(red: 0.83, green: 0.69, blue: 0.42, alpha: 1) : NSColor.white.withAlphaComponent(0.6)).setStroke()
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            border.lineWidth = 2; border.stroke()
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.65)]
        let text = frameModel.formattedTimestamp as NSString
        let sizeText = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: bounds.width - sizeText.width - 6, y: bounds.height - sizeText.height - 6), withAttributes: attributes)
        if picked { ("✓" as NSString).draw(at: CGPoint(x: 6, y: 6), withAttributes: [.font: NSFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: NSColor(red: 0.83, green: 0.69, blue: 0.42, alpha: 1), .backgroundColor: NSColor.black.withAlphaComponent(0.5)]) }
    }
}
