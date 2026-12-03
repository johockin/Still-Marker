import AppKit
import QuartzCore

/// Native reusable cells; neither scrolling nor hover publishes SwiftUI state.
@MainActor public final class NativeFrameGrid: NSView, NSCollectionViewDataSource {
    public let scrollView = GridScrollView()
    public let collectionView = GridCollectionView()
    private let gridLayout = FrameGridLayout()
    private var frames: [Frame] = []
    private var picked: Set<Int> = []
    private var loadedCount = 0
    private var zoom: Double = 0
    private var complete = false
    private var follow = GridFollowState()
    private var timer: Timer?
    private var displayDriver: AnyObject?
    private var lastTick = CACurrentMediaTime()
    private var lastWidth: CGFloat = -1
    private var pendingReveal: Int?
    private var hovered: Int?
    private let loupe = CALayer()
    public var onOpen: ((Int) -> Void)?
    public var onPick: ((Int) -> Void)?
    public var onFocus: ((Int) -> Void)?
    public private(set) var focusedIndex = 0
    public var geometry: GridGeometry { gridLayout.geometry }
    public var visibleItemCount: Int { loadedCount }
    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        collectionView.backgroundColors = [.clear]
        collectionView.collectionViewLayout = gridLayout
        collectionView.dataSource = self
        collectionView.register(GridFrameItem.self, forItemWithIdentifier: .init("frame"))
        scrollView.documentView = collectionView
        addSubview(scrollView)
        // A sibling layer above the entire scroll view: never clipped by a cell or row.
        loupe.contentsGravity = .resizeAspect
        loupe.backgroundColor = NSColor.black.cgColor
        loupe.cornerRadius = 2
        loupe.shadowColor = NSColor.black.cgColor
        loupe.shadowOpacity = 0.45
        loupe.shadowRadius = 12
        loupe.isHidden = true
        layer?.addSublayer(loupe)
        collectionView.indexAtPoint = { [weak self] in self?.geometry.index(at: $0) }
        collectionView.onHover = { [weak self] point in self?.hover(at: point) }
        collectionView.onClick = { [weak self] index in
            guard let self else { return }
            self.focus(index); self.onOpen?(index)
        }
        collectionView.onKey = { [weak self] key in self?.key(key) }
        scrollView.onUserBegin = { [weak self] in
            self?.follow.beginInteraction(); self?.hideLoupe()
        }
        scrollView.onUserMoved = { [weak self] in
            guard let self else { return }
            self.follow.userMoved(offset: self.scrollView.contentView.bounds.minY, bottom: self.bottom)
        }
        scrollView.onUserEnd = { [weak self] in self?.follow.endInteraction() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private var bottom: CGFloat { max(0, geometry.contentHeight - scrollView.contentSize.height) }

    public func update(frames: [Frame], picked: Set<Int>, zoom: Double, complete: Bool, reveal: Int? = nil) {
        let replacement = self.frames.first?.id != frames.first?.id || frames.count < self.frames.count
        let changedPicks = self.picked.symmetricDifference(picked)
        let layoutChanged = self.zoom != zoom || self.frames.count != frames.count
        self.frames = frames; self.picked = picked; self.zoom = zoom; self.complete = complete
        if replacement {
            loadedCount = 0; follow = GridFollowState(); collectionView.reloadData()
        }
        if let reveal, frames.indices.contains(reveal) {
            pendingReveal = reveal; focusedIndex = reveal; follow.reveal()
        }
        if layoutChanged { refreshLayout() }
        for path in collectionView.indexPathsForVisibleItems() where changedPicks.contains(path.item) {
            configure(collectionView.item(at: path) as? GridFrameItem, index: path.item)
        }
        if !complete { hideLoupe() }
        advanceLoading()
        startTimer()
    }
    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        if lastWidth != scrollView.contentSize.width {
            lastWidth = scrollView.contentSize.width
            hideLoupe(); refreshLayout()
        }
        landIfReady()
    }
    private func refreshLayout() {
        hideLoupe()
        gridLayout.geometry = GridGeometry(width: max(1, scrollView.contentSize.width), count: frames.count, zoom: zoom)
        gridLayout.invalidateLayout()
        collectionView.frame.size = CGSize(width: max(1, scrollView.contentSize.width), height: max(scrollView.contentSize.height, geometry.contentHeight))
    }
    private func advanceLoading() {
        guard loadedCount < frames.count else { landIfReady(); return }
        let old = loadedCount
        loadedCount = min(frames.count, max(old + 32, (pendingReveal ?? -1) + 1))
        collectionView.insertItems(at: Set((old..<loadedCount).map { IndexPath(item: $0, section: 0) }))
        collectionView.layoutSubtreeIfNeeded()
        landIfReady()
    }
    private func landIfReady() {
        guard bounds.height > 0, let index = pendingReveal, index < loadedCount else { return }
        pendingReveal = nil
        scroll(to: min(bottom, max(0, geometry.rect(at: index).midY - scrollView.contentSize.height / 2)))
    }
    private func scroll(to y: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    private func startTimer() {
        guard timer == nil, displayDriver == nil else { return }
        if #available(macOS 14, *), window != nil {
            let link = displayLink(target: self, selector: #selector(displayTick))
            displayDriver = link
            lastTick = CACurrentMediaTime()
            link.add(to: .main, forMode: .common)
            return
        }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc private func displayTick() { tick() }
    private func tick() {
        let now = CACurrentMediaTime(), elapsed = now - lastTick
        lastTick = now
        advanceLoading()
        if !complete || follow.following {
            let current = scrollView.contentView.bounds.minY
            let next = follow.nextOffset(current: current, bottom: bottom, elapsed: elapsed)
            if next != current {
                if #available(macOS 14, *) { scroll(to: next) }
                else {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 1 / 60
                        scrollView.contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: next))
                    }
                }
            }
        }
        if complete && loadedCount == frames.count && (!follow.following || abs(bottom - scrollView.contentView.bounds.minY) < 0.25) { stop() }
    }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        if window != nil { startTimer(); window?.makeFirstResponder(collectionView) }
    }
    public func stop() {
        timer?.invalidate(); timer = nil
        if #available(macOS 14, *) { (displayDriver as? CADisplayLink)?.invalidate() }
        displayDriver = nil
    }
    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { loadedCount }
    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: .init("frame"), for: indexPath)
        configure(item as? GridFrameItem, index: indexPath.item)
        return item
    }
    private func configure(_ item: GridFrameItem?, index: Int) {
        guard frames.indices.contains(index) else { return }
        item?.card.frameModel = frames[index]
        item?.card.picked = picked.contains(index)
        item?.card.focused = index == focusedIndex
        item?.card.needsDisplay = true
    }
    private func focus(_ index: Int) {
        guard frames.indices.contains(index) else { return }
        focusedIndex = index; onFocus?(index)
        for path in collectionView.indexPathsForVisibleItems() { configure(collectionView.item(at: path) as? GridFrameItem, index: path.item) }
    }
    private func key(_ key: UInt16) {
        switch key {
        case 49, 35: onPick?(hovered ?? focusedIndex)
        case 36: onOpen?(focusedIndex)
        case 123, 124, 125, 126:
            let delta = key == 123 ? -1 : key == 124 ? 1 : key == 125 ? geometry.columns : -geometry.columns
            focus(min(max(0, focusedIndex + delta), frames.count - 1))
            follow.reveal(); pendingReveal = focusedIndex; advanceLoading()
        default: break
        }
    }
    private func hideLoupe() { hovered = nil; loupe.isHidden = true; loupe.removeAllAnimations() }
    private func hover(at point: NSPoint?) {
        guard complete, let point, let index = geometry.index(at: point), index < loadedCount else { hideLoupe(); return }
        guard hovered != index else { return }
        let entering = hovered == nil
        hovered = index
        let rect = convert(geometry.rect(at: index), from: collectionView)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        loupe.contents = frames[index].thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
        loupe.bounds = CGRect(origin: .zero, size: CGSize(width: rect.width * 1.8, height: rect.height * 1.8))
        loupe.position = CGPoint(x: rect.midX, y: rect.midY)
        loupe.isHidden = false
        CATransaction.commit()
        loupe.removeAllAnimations()
        if entering {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1 / 1.8; grow.toValue = 1; grow.duration = 0.15
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            loupe.add(grow, forKey: "grow")
        }
    }
}

@MainActor public final class GridScrollView: NSScrollView {
    var onUserBegin: (() -> Void)?
    var onUserMoved: (() -> Void)?
    var onUserEnd: (() -> Void)?
    private var trackingScroller = false
    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let scroller = GridScroller()
        scroller.onBegin = { [weak self] in self?.trackingScroller = true; self?.onUserBegin?() }
        scroller.onEnd = { [weak self] in
            self?.onUserMoved?(); self?.trackingScroller = false; self?.onUserEnd?()
        }
        verticalScroller = scroller
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func scrollWheel(with event: NSEvent) {
        onUserBegin?()
        super.scrollWheel(with: event)
        onUserMoved?(); onUserEnd?()
    }
    public override func reflectScrolledClipView(_ cView: NSClipView) {
        super.reflectScrolledClipView(cView)
        if trackingScroller { onUserMoved?() }
    }
}

@MainActor private final class GridScroller: NSScroller {
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        onBegin?()
        defer { onEnd?() }
        super.mouseDown(with: event)
    }
}

@MainActor public final class GridCollectionView: NSCollectionView {
    var indexAtPoint: ((NSPoint) -> Int?)?
    var onHover: ((NSPoint?) -> Void)?
    var onClick: ((Int) -> Void)?
    var onKey: ((UInt16) -> Void)?
    private var tracking: NSTrackingArea?
    public override var acceptsFirstResponder: Bool { true }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    public override func mouseMoved(with event: NSEvent) { onHover?(convert(event.locationInWindow, from: nil)) }
    public override func mouseExited(with event: NSEvent) { onHover?(nil) }
    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let index = indexAtPoint?(convert(event.locationInWindow, from: nil)) { onClick?(index) }
    }
    public override func keyDown(with event: NSEvent) { onKey?(event.keyCode) }
}
