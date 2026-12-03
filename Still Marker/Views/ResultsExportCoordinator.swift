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

    func exportSingle(videoURL: URL?, frame: Frame, format: Binding<ExportFormat>) {
        guard let videoURL, !isExporting, pendingPanel == nil else { return }
        let panel = NSSavePanel()
        panel.title = "Export Frame"
        panel.allowedContentTypes = []
        panel.nameFieldStringValue = FrameExporter.filename(videoURL: videoURL, timestamp: frame.timestamp) + "." + format.wrappedValue.fileExtension
        panel.canCreateDirectories = true
        let selector = addFormatAccessory(to: panel, selected: format.wrappedValue)
        let presentationToken = generation
        pendingPanel = panel
        panel.begin { [weak self] response in
            guard let self, self.generation == presentationToken else { return }
            self.pendingPanel = nil
            guard response == .OK, let chosenURL = panel.url else { return }
            let selectedFormat = ExportFormat.allCases[selector.indexOfSelectedItem]
            format.wrappedValue = selectedFormat
            let destination = chosenURL.deletingPathExtension().appendingPathExtension(selectedFormat.fileExtension)
            self.cancel()
            let token = self.generation
            self.isExporting = true
            self.exportTask = Task {
                defer { if self.generation == token { self.isExporting = false } }
                do {
                    try await FrameExporter.exportSingle(videoURL: videoURL, timestamp: frame.timestamp,
                        format: selectedFormat, to: destination, processor: VideoProcessor.shared)
                    guard !Task.isCancelled, self.generation == token else { return }
                    self.message = "Exported: \(destination.lastPathComponent)"
                } catch is CancellationError { } catch {
                    guard !Task.isCancelled, self.generation == token else { return }
                    self.message = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func exportBatch(videoURL: URL?, frames: [Frame], format: Binding<ExportFormat>,
                     onSuccess: @escaping () -> Void = {}) {
        guard let videoURL, !frames.isEmpty, !isExporting, pendingPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Select Export Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let selector = addFormatAccessory(to: panel, selected: format.wrappedValue)
        let presentationToken = generation
        pendingPanel = panel
        panel.begin { [weak self] response in
            guard let self, self.generation == presentationToken else { return }
            self.pendingPanel = nil
            guard response == .OK, let destination = panel.url else { return }
            let selectedFormat = ExportFormat.allCases[selector.indexOfSelectedItem]
            format.wrappedValue = selectedFormat
            self.cancel()
            let token = self.generation
            self.isExporting = true
            self.message = "Exporting \(frames.count) frames…"
            self.exportTask = Task {
                let result = await FrameExporter.exportBatch(videoURL: videoURL, frames: frames,
                    format: selectedFormat, to: destination, processor: VideoProcessor.shared,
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

    private func addFormatAccessory(to panel: NSSavePanel, selected: ExportFormat) -> NSPopUpButton {
        let selector = NSPopUpButton(frame: NSRect(x: 70, y: 0, width: 160, height: 30))
        selector.addItems(withTitles: ExportFormat.allCases.map(\.rawValue))
        selector.selectItem(at: ExportFormat.allCases.firstIndex(of: selected) ?? 0)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 230, height: 30))
        let label = NSTextField(labelWithString: "Format:")
        label.frame = NSRect(x: 0, y: 5, width: 60, height: 20)
        accessory.addSubview(label)
        accessory.addSubview(selector)
        panel.accessoryView = accessory
        if let openPanel = panel as? NSOpenPanel { openPanel.isAccessoryViewDisclosed = true }
        return selector
    }

}
