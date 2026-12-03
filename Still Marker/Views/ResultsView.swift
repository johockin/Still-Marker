import SwiftUI
import AppKit
import StillMarkerCore

struct ResultsView: View {
    @ObservedObject var viewModel: AppViewModel
    @StateObject private var exporter = ResultsExportCoordinator()
    @State private var densityTask: Task<Void, Never>?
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
                    onMessage: { toast = $0 },
                    onCopy: copy)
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
        .onDisappear { densityTask?.cancel(); exporter.cancel() }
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
                onExportAll: exportAll, onCancelExport: { exporter.cancel(); exporter.message = "Export cancelled" },
                onDensity: changeDensity, onContactSheet: exportContactSheet)
            if viewModel.skippedFrameCount > 0 {
                Text("\(viewModel.skippedFrameCount) frames could not be decoded. Available frames are ready to use.")
                    .font(.callout).foregroundStyle(Theme.textSecondary).padding(8)
            }
            NativeGridBridge(frames: viewModel.extractedFrames, pickedIndices: Set(picks.keys),
                zoom: storedZoom, complete: viewModel.isExtractionComplete, currentIndex: currentIndex,
                revealOnMount: hasOpenedPreview,
                onCopy: { index in
                    guard !viewModel.isReextracting, viewModel.extractedFrames.indices.contains(index) else { return }
                    copy(viewModel.extractedFrames[index])
                },
                onOpen: open, onFocus: { currentIndex = $0 }, onPick: { index in
                    guard !viewModel.isReextracting, viewModel.extractedFrames.indices.contains(index) else { return }
                    if picks[index] != nil { picks.removeValue(forKey: index) }
                    else { picks[index] = viewModel.extractedFrames[index] }
                })
        }
    }

    @ViewBuilder private var notice: some View {
        if let message = viewModel.errorBannerMessage ?? toast ?? exporter.message {
            MarkerNotice(message: message) {
                toast = nil; exporter.message = nil; viewModel.errorBannerMessage = nil
            }
        }
    }

    private func open(_ index: Int) {
        guard !viewModel.isReextracting, viewModel.extractedFrames.indices.contains(index) else { return }
        currentIndex = index
        hasOpenedPreview = true
        previewing = true
    }

    private func copy(_ frame: Frame) {
        guard !viewModel.isReextracting else { return }
        toast = nil; viewModel.errorBannerMessage = nil
        exporter.copy(videoURL: viewModel.selectedVideoURL, frame: frame)
    }
    private func exportAll() {
        guard !viewModel.isReextracting else { return }
        exporter.exportBatch(videoURL: viewModel.selectedVideoURL, frames: viewModel.extractedFrames, format: $format)
    }
    private func exportPicks() {
        guard !viewModel.isReextracting else { return }
        let snapshot = picks
        exporter.exportBatch(videoURL: viewModel.selectedVideoURL, frames: sortedPicks, format: $format) {
            // Keep picks made or changed while the export was running.
            for (index, frame) in snapshot where picks[index] == frame { picks.removeValue(forKey: index) }
        }
    }
    private func exportContactSheet() {
        guard !viewModel.isReextracting else { return }
        exporter.exportContactSheet(videoURL: viewModel.selectedVideoURL,
            frames: picks.isEmpty ? viewModel.extractedFrames : sortedPicks, duration: viewModel.videoDuration)
    }
    private func changeDensity(_ density: ExtractionDensity) {
        guard density != viewModel.extractionDensity, !viewModel.isReextracting, !exporter.isExporting else { return }
        toast = nil; exporter.message = nil; viewModel.errorBannerMessage = nil
        let snapshot = sortedPicks
        densityTask = Task { @MainActor in
            do {
                let retained = try await viewModel.reextractFrames(density: density, picks: snapshot)
                try Task.checkCancellation()
                picks = Dictionary(uniqueKeysWithValues: retained.compactMap { frame in
                    viewModel.extractedFrames.firstIndex(where: { $0.id == frame.id }).map { ($0, frame) }
                })
                currentIndex = 0
                _ = viewModel.consumeTheatricalPicks()
                _ = viewModel.consumePendingRestore()
                toast = "Updated frames · \(picks.count) picks retained"
                persist()
            } catch is CancellationError { } catch {
                viewModel.errorBannerMessage = "Could not update frames: \(error.localizedDescription)"
            }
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
    let onCopy: (Int) -> Void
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
        grid.onCopy = onCopy
        grid.onOpen = onOpen
        grid.onFocus = onFocus
        grid.onPick = onPick
        grid.update(frames: frames, picks: pickedIndices, zoom: zoom,
                    extractionComplete: complete, focusedIndex: currentIndex)
    }
}
