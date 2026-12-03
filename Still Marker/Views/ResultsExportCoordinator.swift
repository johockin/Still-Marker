import SwiftUI
import AppKit
import StillMarkerCore

@MainActor
final class ResultsExportCoordinator: ObservableObject {
    @Published var message: String?
    @Published var isExporting = false
    private var exportTask: Task<Void, Never>?
    private var generation = UUID()
    private var pendingPanel: NSSavePanel?

    func cancel() {
        generation = UUID()
        pendingPanel?.cancel(nil)
        pendingPanel = nil
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
    }

    func exportSingle(videoURL: URL?, frame: Frame, format: ExportFormat) {
        guard let videoURL, !isExporting, pendingPanel == nil else { return }
        let panel = NSSavePanel()
        panel.title = "Export Frame"
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = FrameExporter.filename(videoURL: videoURL, timestamp: frame.timestamp) + "." + format.fileExtension
        panel.canCreateDirectories = true
        let presentationToken = generation
        pendingPanel = panel
        panel.begin { [weak self] response in
            guard let self, self.generation == presentationToken else { return }
            self.pendingPanel = nil
            guard response == .OK, let destination = panel.url else { return }
            self.cancel()
            let token = self.generation
            self.isExporting = true
            self.exportTask = Task {
                defer { if self.generation == token { self.isExporting = false } }
                do {
                    try await FrameExporter.exportSingle(videoURL: videoURL, timestamp: frame.timestamp,
                        format: format, to: destination, processor: VideoProcessor.shared)
                    guard !Task.isCancelled, self.generation == token else { return }
                    self.message = "Exported: \(destination.lastPathComponent)"
                } catch is CancellationError { } catch {
                    guard !Task.isCancelled, self.generation == token else { return }
                    self.message = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func exportBatch(videoURL: URL?, frames: [Frame], format: ExportFormat,
                     onSuccess: @escaping () -> Void = {}) {
        guard let videoURL, !frames.isEmpty, !isExporting, pendingPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Select Export Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let presentationToken = generation
        pendingPanel = panel
        panel.begin { [weak self] response in
            guard let self, self.generation == presentationToken else { return }
            self.pendingPanel = nil
            guard response == .OK, let destination = panel.url else { return }
            self.cancel()
            let token = self.generation
            self.isExporting = true
            self.message = "Exporting \(frames.count) frames…"
            self.exportTask = Task {
                let result = await FrameExporter.exportBatch(videoURL: videoURL, frames: frames,
                    format: format, to: destination, processor: VideoProcessor.shared,
                    onProgress: { done, total in
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == token, self.isExporting else { return }
                            self.message = "Exporting \(done) of \(total)…"
                        }
                    })
                guard self.generation == token else { return }
                self.isExporting = false
                self.message = "Exported \(result.succeeded); \(result.failed) failed; \(result.cancelled) cancelled"
                if result.failed == 0 && result.cancelled == 0 { onSuccess() }
            }
        }
    }
}
