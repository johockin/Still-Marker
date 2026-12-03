import AppKit
import SwiftUI
import StillMarkerCore

struct DensitySelector: View {
    @Binding var selection: ExtractionDensity
    var body: some View {
        Picker("Density", selection: $selection) {
            ForEach(ExtractionDensity.allCases, id: \.self) { density in
                Text(density == .auto ? "Auto" : "\(density.rawValue) s").tag(density)
            }
        }
        .frame(width: 145).controlSize(.large)
        .help("Time between extracted frames")
    }
}

struct KeyboardLegend: View {
    let dismiss: () -> Void
    var body: some View {
        MarkerNotice(message: "P / Space  pick · Arrows  browse / nudge · Shift-arrows  wider nudge · Esc  back · ⌘C  copy", dismiss: dismiss)
    }
}

struct FirstRunLegend: View {
    @AppStorage(WindowPreferences.legendKey) private var dismissed = false
    var body: some View {
        if !dismissed {
            KeyboardLegend { WindowPreferences().dismissLegend(); dismissed = true }
        }
    }
}

/// Observes the actual content window, never the Settings or another app window.
struct WindowFramePersistence: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
    func updateNSView(_ view: WindowObserver, context: Context) {}
}

final class WindowObserver: NSView {
    private weak var observedWindow: NSWindow?
    private let preferences = WindowPreferences()
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, observedWindow !== window else { return }
        NotificationCenter.default.removeObserver(self)
        observedWindow = window
        restore()
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(save), name: name, object: window)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(restore), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func save() {
        guard let window = observedWindow, !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        preferences.save(window.frame)
    }
    @objc private func restore() {
        guard let window = observedWindow, !window.styleMask.contains(.fullScreen),
              let frame = preferences.restoredFrame(displays: NSScreen.screens.map(\.visibleFrame)) else { return }
        window.minSize = NSSize(width: min(800, frame.width), height: min(600, frame.height))
        window.setFrame(frame, display: false)
    }
    deinit { NotificationCenter.default.removeObserver(self) }
}
