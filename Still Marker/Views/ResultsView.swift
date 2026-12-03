import SwiftUI
import AppKit
import StillMarkerCore

struct ResultsView: View {
    @ObservedObject var viewModel: AppViewModel
    @StateObject private var exporter = ResultsExportCoordinator()
    @State private var previewing = false
    @State private var hasOpenedPreview = false
    @State private var gear: NudgeGear = .fine
    @State private var currentIndex = 0
    @State private var picks: [Int: Frame] = [:]
    @State private var format: ExportFormat = .png
    @State private var isDragOver = false
    @State private var toast: String?
    @State private var restore: PersistedSession?
    @AppStorage("gridZoom") private var storedZoom: Double = 0

    private var zoom: Binding<Double> {
        Binding(get: { ResultsPresentation.thumbnailSize(frameCount: viewModel.extractedFrames.count, zoom: storedZoom) }, set: { storedZoom = $0 })
    }
    private var sortedPicks: [Frame] { picks.keys.sorted().compactMap { picks[$0] } }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if previewing {
                FramePreviewView(viewModel: viewModel, currentIndex: $currentIndex, picks: $picks, gear: $gear,
                    onBack: { previewing = false }, onExportAll: exportAll,
                    onExport: { exporter.exportSingle(videoURL: viewModel.selectedVideoURL, frame: $0, format: $format) },
                    onMessage: { toast = $0 })
            } else { grid }
            if isDragOver {
                Theme.overlayScrim.ignoresSafeArea()
                Text("Drop to load new video").font(.title2).foregroundStyle(.white)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { notice }
        .onDrop(of: [.fileURL], isTargeted: $isDragOver, perform: handleDrop)
        .onAppear {
            restore = viewModel.consumePendingRestore()
            applyRestore()
            for frame in viewModel.consumeTheatricalPicks() {
                if let index = viewModel.extractedFrames.firstIndex(where: { $0.id == frame.id }) { picks[index] = frame }
            }
        }
        .onChange(of: viewModel.isExtractionComplete) { complete in if complete { applyRestore() } }
        .onChange(of: picks) { _ in persist() }
        .onChange(of: currentIndex) { _ in persist() }
        .onChange(of: previewing) { _ in persist() }
        .onChange(of: format) { _ in persist() }
        .onDisappear { exporter.cancel() }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
            toast = nil
        }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ResultsHeaderView(viewModel: viewModel, pickCount: picks.count, zoom: zoom, format: $format,
                isExporting: exporter.isExporting, onExportPicks: exportPicks,
                onExportAll: exportAll, onCancelExport: { exporter.cancel(); exporter.message = "Export cancelled" })
            if viewModel.skippedFrameCount > 0 {
                Text("\(viewModel.skippedFrameCount) frames could not be decoded. Available frames are ready to use.")
                    .font(.callout).foregroundStyle(Theme.textSecondary).padding(8)
            }
            NativeGridBridge(frames: viewModel.extractedFrames, pickedIndices: Set(picks.keys),
                zoom: storedZoom, complete: viewModel.isExtractionComplete, currentIndex: currentIndex,
                revealOnMount: hasOpenedPreview,
                onOpen: open, onFocus: { currentIndex = $0 }, onPick: { index in
                    guard viewModel.extractedFrames.indices.contains(index) else { return }
                    if picks[index] != nil { picks.removeValue(forKey: index) }
                    else { picks[index] = viewModel.extractedFrames[index] }
                })
        }
    }

    @ViewBuilder private var notice: some View {
        if let message = toast ?? exporter.message ?? viewModel.errorBannerMessage {
            HStack {
                Text(message).font(.callout)
                Button("Dismiss") { toast = nil; exporter.message = nil; viewModel.errorBannerMessage = nil }
            }.padding().background(.regularMaterial).cornerRadius(8).padding(24)
        }
    }

    private func open(_ index: Int) {
        guard viewModel.extractedFrames.indices.contains(index) else { return }
        currentIndex = index
        hasOpenedPreview = true
        previewing = true
    }

    private func exportAll() {
        exporter.exportBatch(videoURL: viewModel.selectedVideoURL, frames: viewModel.extractedFrames, format: $format)
    }
    private func exportPicks() {
        let snapshot = picks
        exporter.exportBatch(videoURL: viewModel.selectedVideoURL, frames: sortedPicks, format: $format) {
            // Keep picks made or changed while the export was running.
            for (index, frame) in snapshot where picks[index] == frame { picks.removeValue(forKey: index) }
        }
    }
    private func persist() {
        // Defer until extraction finishes so an early grid visit cannot erase pending picks.
        guard restore == nil else { return }
        let indices = picks.keys.sorted()
        viewModel.persistSession(pickTimestamps: indices.compactMap { picks[$0]?.timestamp },
            pickSourceIndices: indices, viewMode: previewing ? "framePreview" : "grid",
            frameIndex: currentIndex, format: format.rawValue)
    }
    private func applyRestore() {
        guard viewModel.isExtractionComplete, let saved = restore else { return }
        let matched = SessionStore.matchRestoredPicks(saved: saved, in: viewModel.extractedFrames)
        for frame in matched.frames {
            if let index = viewModel.extractedFrames.firstIndex(where: { $0.id == frame.id }) { picks[index] = frame }
        }
        format = ExportFormat(rawValue: saved.selectedExportFormat) ?? .png
        // Restore picks + format without yanking a user who already started browsing.
        // Landing on grid is intentionally preserved for safe "where am I" orientation.
        if !previewing && currentIndex == 0 && viewModel.extractedFrames.indices.contains(saved.lastFrameIndex) {
            currentIndex = saved.lastFrameIndex
        }
        restore = nil
        if !matched.frames.isEmpty { toast = "Restored \(matched.frames.count) picks from last session" }
    }
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
            guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                guard SupportedMedia.isSupported(url: url) else {
                    toast = SupportedMedia.unsupportedMessage(for: url)
                    return
                }
                exporter.cancel()
                viewModel.startProcessing(videoURL: url)
            }
        }
        return true
    }
}

private struct NativeGridBridge: NSViewRepresentable {
    let frames: [Frame]
    let pickedIndices: Set<Int>
    let zoom: Double
    let complete: Bool
    let currentIndex: Int
    let revealOnMount: Bool
    let onOpen: (Int) -> Void
    let onFocus: (Int) -> Void
    let onPick: (Int) -> Void

    func makeNSView(context: Context) -> NativeResultsGrid {
        let grid = NativeResultsGrid(frame: .zero)
        grid.gold = NSColor(Theme.gold)
        updateNSView(grid, context: context)
        // Re-created after preview: Esc lands on the exact source frame.
        if complete || revealOnMount || currentIndex > 0 { grid.reveal(currentIndex) }
        return grid
    }
    func updateNSView(_ grid: NativeResultsGrid, context: Context) {
        grid.onOpen = onOpen
        grid.onFocus = onFocus
        grid.onPick = onPick
        grid.update(frames: frames, picks: pickedIndices, zoom: zoom,
                    extractionComplete: complete, focusedIndex: currentIndex)
    }
}
