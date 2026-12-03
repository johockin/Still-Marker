import AppKit
import QuartzCore
import CoreVideo

/// AppKit owns scrolling, cell reuse, hover and animation. SwiftUI supplies only data changes.
public final class NativeResultsGrid: NSView, NSCollectionViewDataSource {
    public let scrollView = GridScrollView()
    public let collectionView = GridCollectionView()
    private let gridLayout = NativeGridLayout()
    private let loupe = PassthroughGridView()
    private let loupeLayer = CALayer()
    private var displayClock: GridDisplayClock?
    private var frames: [Frame] = []
    private var picks: Set<Int> = []
    private var zoom: Double = 0
    private var complete = false
    private var hovered: Int?
    private var focused = 0
    private var pendingReveal: Int?
    private var lastTick: CFTimeInterval = 0
    public private(set) var follow = GridFollowState()
    public var onOpen: ((Int) -> Void)?
    public var onCopy: ((Int) -> Void)?
    public var onPick: ((Int) -> Void)?
    public var onFocus: ((Int) -> Void)?
    public var gold = NSColor.systemYellow
    public var geometry: GridGeometry { gridLayout.geometry }
    public override var isFlipped: Bool { true }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        collectionView.backgroundColors = [.clear]
        collectionView.collectionViewLayout = gridLayout
        collectionView.dataSource = self
        collectionView.register(NativeGridItem.self, forItemWithIdentifier: .init("frame"))
        scrollView.documentView = collectionView
        addSubview(scrollView)
        loupe.wantsLayer = true
        loupe.layer?.masksToBounds = false
        loupe.layer?.addSublayer(loupeLayer)
        loupeLayer.contentsGravity = .resizeAspect
        loupeLayer.shadowColor = NSColor.black.cgColor
        loupeLayer.shadowOpacity = 0.45
        loupeLayer.shadowRadius = 12
        loupeLayer.shadowOffset = CGSize(width: 0, height: -6)
        loupeLayer.isHidden = true
        addSubview(loupe)
        collectionView.onCopy = { [weak self] in
            guard let self, !self.frames.isEmpty else { return }
            self.onCopy?(self.hovered ?? self.focused)
        }
        collectionView.onPoint = { [weak self] point in self?.hover(at: point) }
        collectionView.onClick = { [weak self] point in
            guard let self, let index = self.index(at: point) else { return }
            self.focused = index
            self.onFocus?(index)
            self.onOpen?(index)
        }
        collectionView.onKey = { [weak self] event in self?.key(event) ?? false }
        scrollView.onManualStart = { [weak self] in
            self?.follow.beginManualScroll()
            self?.hideLoupe()
        }
        scrollView.onManualEnd = { [weak self] in
            guard let self else { return }
            self.follow.endManualScroll(offset: self.scrollView.contentView.bounds.minY, bottom: self.bottom)
        }
        displayClock = GridDisplayClock { [weak self] in self?.tick() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            displayClock?.start()
            window?.makeFirstResponder(collectionView)
        } else { displayClock?.stop() }
    }

    public func update(frames newFrames: [Frame], picks: Set<Int>, zoom: Double,
                       extractionComplete: Bool, focusedIndex: Int) {
        let previousCount = frames.count
        let replaced = previousCount > newFrames.count || (frames.first?.id != newFrames.first?.id && previousCount > 0)
        let oldPicks = self.picks
        let oldFocus = focused
        let geometryChanged = zoom != self.zoom || frames.count != newFrames.count
        frames = newFrames
        self.picks = picks
        self.zoom = zoom
        complete = extractionComplete
        focused = focusedIndex
        if replaced { follow = GridFollowState(); hideLoupe() }
        if geometryChanged || replaced {
            hideLoupe()
            updateGeometry()
        }
        if replaced || previousCount == 0 {
            collectionView.reloadData()
        } else if frames.count > previousCount {
            // Insert only new cells; existing thumbnails are neither diffed nor rebuilt.
            collectionView.insertItems(at: Set((previousCount..<frames.count).map { IndexPath(item: $0, section: 0) }))
        }
        let changed = oldPicks.symmetricDifference(picks).union(oldFocus == focused ? [] : [oldFocus, focused])
        for index in changed where frames.indices.contains(index) {
            if let item = collectionView.item(at: IndexPath(item: index, section: 0)) { configure(item, at: index) }
        }
        if oldFocus != focused { reveal(focused) }
        if let hovered, oldPicks.contains(hovered) != picks.contains(hovered) {
            let point = CGPoint(x: geometry.rect(at: hovered).midX, y: geometry.rect(at: hovered).midY)
            hideLoupe()
            hover(at: point)
        }
        if !complete { hideLoupe() }
        needsLayout = true
    }

    public func reveal(_ index: Int) {
        pendingReveal = index
        follow.revealFrame()
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        loupe.frame = bounds
        if geometry.width != scrollView.contentSize.width { hideLoupe(); updateGeometry() }
        collectionView.layoutSubtreeIfNeeded()
        if let index = pendingReveal, frames.indices.contains(index), bounds.height > 0 {
            pendingReveal = nil
            let rect = geometry.rect(at: index)
            setOffset(min(bottom, max(0, rect.midY - scrollView.contentSize.height / 2)))
        }
    }
    private func updateGeometry() {
        gridLayout.geometry = GridGeometry(width: max(1, scrollView.contentSize.width), count: frames.count, zoom: zoom)
        gridLayout.invalidateLayout()
        collectionView.setFrameSize(CGSize(width: geometry.width, height: max(scrollView.contentSize.height, geometry.contentSize.height)))
    }
    private var bottom: CGFloat { max(0, geometry.contentSize.height - scrollView.contentSize.height) }
    private func setOffset(_ y: CGFloat) {
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 15, lastTick == 0 ? 1.0 / 60 : now - lastTick)
        lastTick = now
        // Finish the final glide when extraction completes, unless a human has interrupted it.
        guard let target = follow.target(bottom: bottom, extracting: !complete || follow.isFollowing) else { return }
        let current = scrollView.contentView.bounds.minY
        let distance = target - current
        guard abs(distance) > 0.1 else { return }
        let next = GridFollowState.nextOffset(current: current, target: target, elapsed: dt)
        setOffset(next)
    }
    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { frames.count }
    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: .init("frame"), for: indexPath)
        configure(item, at: indexPath.item)
        return item
    }
    private func configure(_ item: NSCollectionViewItem, at index: Int) {
        guard let card = item.view as? GridCardView else { return }
        card.frameImage = frames[index]
        card.gold = gold
        card.picked = picks.contains(index)
        card.focused = focused == index
        card.showTimecode = hovered == index
        card.setAccessibilityLabel("Frame \(index + 1), \(frames[index].formattedTimestamp)\(picks.contains(index) ? ", picked" : "")")
    }
    private func index(at point: CGPoint) -> Int? {
        guard point.x >= 40, point.y >= 24 else { return nil }
        let column = Int((point.x - 40) / (geometry.cellSize.width + GridGeometry.gap))
        let row = Int((point.y - 24) / (geometry.cellSize.height + GridGeometry.gap))
        let index = row * geometry.columns + column
        guard column < geometry.columns, frames.indices.contains(index), geometry.rect(at: index).contains(point) else { return nil }
        return index
    }
    private func hideLoupe() {
        let previous = hovered
        hovered = nil
        loupeLayer.isHidden = true
        loupeLayer.removeAllAnimations()
        if let previous, let item = collectionView.item(at: IndexPath(item: previous, section: 0)), frames.indices.contains(previous) { configure(item, at: previous) }
    }
    private func hover(at point: CGPoint?) {
        guard complete, !follow.isInteracting, let point, let index = index(at: point) else { hideLoupe(); return }
        guard hovered != index else { return }
        hideLoupe()
        hovered = index
        let rect = collectionView.convert(geometry.rect(at: index), to: loupe)
        let card = GridCardView(frame: CGRect(origin: .zero, size: rect.size))
        card.frameImage = frames[index]
        card.picked = picks.contains(index)
        card.showTimecode = true
        card.gold = gold
        guard let bitmap = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { return }
        card.cacheDisplay(in: card.bounds, to: bitmap)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        loupeLayer.contents = bitmap.cgImage
        loupeLayer.frame = rect.insetBy(dx: -rect.width * 0.4, dy: -rect.height * 0.4)
        loupeLayer.isHidden = false
        CATransaction.commit()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1 / 1.8
        grow.toValue = 1
        grow.duration = 0.14
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        loupeLayer.add(grow, forKey: "grow")
    }
    private func key(_ event: NSEvent) -> Bool {
        guard !frames.isEmpty, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let old = focused
        switch event.keyCode {
        case 123: focused = max(0, focused - 1)
        case 124: focused = min(frames.count - 1, focused + 1)
        case 125: focused = min(frames.count - 1, focused + geometry.columns)
        case 126: focused = max(0, focused - geometry.columns)
        case 115, 119, 116, 121:
            follow.beginManualScroll()
            hideLoupe()
            let offset = scrollView.contentView.bounds.minY
            let page = scrollView.contentSize.height * 0.9
            let target: CGFloat = event.keyCode == 115 ? 0 : event.keyCode == 119 ? bottom : offset + (event.keyCode == 116 ? -page : page)
            setOffset(min(bottom, max(0, target)))
            follow.endManualScroll(offset: scrollView.contentView.bounds.minY, bottom: bottom)
            return true
        case 49, 35: onPick?(hovered ?? focused); return true
        case 36: onOpen?(focused); return true
        default: return false
        }
        hideLoupe()
        follow.revealFrame()
        collectionView.scrollToItems(at: [IndexPath(item: focused, section: 0)], scrollPosition: .nearestHorizontalEdge.union(.nearestVerticalEdge))
        for index in [old, focused] {
            if let item = collectionView.item(at: IndexPath(item: index, section: 0)) { configure(item, at: index) }
        }
        onFocus?(focused)
        return true
    }
}

private final class PassthroughGridView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isFlipped: Bool { true }
}

/// The display link drives pixels on the main thread, with at most one queued tick.
private final class GridDisplayClock: @unchecked Sendable {
    private var link: CVDisplayLink?
    private let lock = NSLock()
    private var pending = false
    private let action: () -> Void
    init(action: @escaping () -> Void) {
        self.action = action
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        if let link {
            CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, context in
                guard let context else { return kCVReturnSuccess }
                let clock = Unmanaged<GridDisplayClock>.fromOpaque(context).takeUnretainedValue()
                clock.enqueue()
                return kCVReturnSuccess
            }, Unmanaged.passUnretained(self).toOpaque())
        }
    }
    private func enqueue() {
        lock.lock()
        if pending { lock.unlock(); return }
        pending = true
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.pending = false; self.lock.unlock()
            self.action()
        }
    }
    func start() { if let link { CVDisplayLinkStart(link) } }
    func stop() { if let link { CVDisplayLinkStop(link) } }
    deinit { stop() }
}
