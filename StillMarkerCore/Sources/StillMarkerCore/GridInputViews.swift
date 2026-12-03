import AppKit

public final class GridCollectionView: NSCollectionView {
    var onPoint: ((CGPoint?) -> Void)?
    var onClick: ((CGPoint) -> Void)?
    var onCopy: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    private var hoverArea: NSTrackingArea?
    public override var acceptsFirstResponder: Bool { true }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    public override func mouseMoved(with event: NSEvent) { onPoint?(convert(event.locationInWindow, from: nil)) }
    public override func mouseExited(with event: NSEvent) { onPoint?(nil) }
    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onClick?(convert(event.locationInWindow, from: nil))
    }
    @objc public func copy(_ sender: Any?) { onCopy?() }
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.charactersIgnoringModifiers == "c", event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           window?.firstResponder === self {
            copy(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    public override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

public final class GridScrollView: NSScrollView {
    var onManualStart: (() -> Void)?
    var onManualEnd: (() -> Void)?
    private var finishScroll: DispatchWorkItem?
    public override init(frame: NSRect) {
        super.init(frame: frame)
        let scroller = GridScroller()
        scroller.onStart = { [weak self] in self?.onManualStart?() }
        scroller.onEnd = { [weak self] in self?.onManualEnd?() }
        verticalScroller = scroller
        NotificationCenter.default.addObserver(self, selector: #selector(beginLive), name: NSScrollView.willStartLiveScrollNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(endLive), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func beginLive() { onManualStart?() }
    @objc private func endLive() { onManualEnd?() }
    public override func scrollWheel(with event: NSEvent) {
        finishScroll?.cancel()
        onManualStart?()
        super.scrollWheel(with: event)
        // Includes ordinary mice (no phase), trackpad gestures and momentum.
        let work = DispatchWorkItem { [weak self] in self?.onManualEnd?() }
        finishScroll = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
    deinit { finishScroll?.cancel(); NotificationCenter.default.removeObserver(self) }
}

private final class GridScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    var onStart: (() -> Void)?
    var onEnd: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        onStart?()
        super.mouseDown(with: event)
        onEnd?()
    }
}
