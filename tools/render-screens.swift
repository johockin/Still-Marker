import AppKit
import SwiftUI
import StillMarkerCore

// Standalone headless fixture renderer. No windows, app launch, media access or real session writes.
@main struct RenderScreens {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_RUNNER_STILLMARKER_SHOTS"]!)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let frames = (0..<24).map { index in
            let image = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { rect in
                NSColor(calibratedHue: CGFloat(index % 12) / 12, saturation: 0.35, brightness: 0.55, alpha: 1).setFill()
                rect.fill()
                ("STILL MARKER  /  \(index + 1)" as NSString).draw(at: NSPoint(x: 40, y: 160), withAttributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.white])
                return true
            }
            return Frame(timestamp: Double(index * 5), image: image)
        }
        let model = AppViewModel(sessionStore: SessionStore(fileURL: directory.appendingPathComponent("fixture-session.json")))
        for scheme in [ColorScheme.light, .dark] {
            let name = scheme == .dark ? "dark" : "light"
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            UserDefaults.standard.setVolatileDomain(["appearance": name, WindowPreferences.legendKey: false], forName: UserDefaults.argumentDomain)
            func shot<V: View>(_ title: String, _ view: V, width: CGFloat = 1100, height: CGFloat = 800) throws {
                let host = NSHostingView(rootView: view.frame(width: width, height: height).background(Theme.background).environment(\.colorScheme, scheme))
                host.frame = NSRect(x: 0, y: 0, width: width, height: height)
                host.layoutSubtreeIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No bitmap: \(title)") }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 2000 else { fatalError("Empty render: \(title)") }
                try png.write(to: directory.appendingPathComponent("\(title)-\(name).png"))
                print("HEADLESS \(title)-\(name): \(Int(width))×\(Int(height)), \(png.count) bytes")
            }
            model.state = .upload
            try shot("upload", ContentView(viewModel: model))
            model.state = .processing
            model.processingMessage = "Analyzing video…"
            model.selectedVideoURL = directory.appendingPathComponent("A quiet afternoon.mov")
            try shot("processing", UploadProcessingView(viewModel: model))
            model.extractedFrames = frames
            model.videoDuration = 120
            model.extractionInterval = 5
            model.isExtractionComplete = true
            model.state = .results
            try shot("grid", ResultsView(viewModel: model))
            try shot("header-narrow", ResultsHeaderView(viewModel: model, pickCount: 12, zoom: .constant(180), format: .constant(.png), isExporting: false, onExportPicks: {}, onExportAll: {}, onCancelExport: {}), width: 800, height: 230)
            try shot("preview", FramePreviewView(viewModel: model, currentIndex: .constant(4), picks: .constant([4: frames[4]]), gear: .constant(.fine), onBack: {}, onExportAll: {}, onExport: { _ in }, onMessage: { _ in }))
            try shot("theater", TheaterScene(frames: frames, transport: TheaterState(), filename: "A quiet afternoon.mov", progress: 0.5, picks: [], pick: { _ in }, cancel: {}))
            try shot("settings", SettingsView(), width: 500, height: 580)
            try shot("legend", KeyboardLegend(dismiss: {}), width: 1000, height: 180)
            try shot("notice", MarkerNotice(message: "Exported 12 frames. Your originals are unchanged.", dismiss: {}), width: 800, height: 160)
        }
    }
}
