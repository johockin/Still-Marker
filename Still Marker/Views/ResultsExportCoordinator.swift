import SwiftUI
import AppKit
import UniformTypeIdentifiers
import StillMarkerCore

@MainActor
final class ResultsExportCoordinator: ObservableObject {
    @Published var message: String?
    @Published var isExporting = false
    private var exportTask: Task<Void, Never>?
    private var generation = UUID()
    private var pendingPanel: NSSavePanel?
    private let processor: any VideoProcessing
    private let writeClipboard: (FramePasteboardData) -> Bool

    init(processor: any VideoProcessing = VideoProcessor.shared,
         writeClipboard: @escaping (FramePasteboardData) -> Bool = { data in
             let item = NSPasteboardItem()
             item.setData(data.tiff, forType: .tiff)
             item.setData(data.png, forType: .png)
             NSPasteboard.general.clearContents()
             return NSPasteboard.general.writeObjects([item])
         }) {
        self.processor = processor
        self.writeClipboard = writeClipboard
    }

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
                        format: selectedFormat, to: destination, processor: self.processor)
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
                    format: selectedFormat, to: destination, processor: self.processor,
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

    func copy(videoURL: URL?, frame: Frame) {
        guard let videoURL, !isExporting, pendingPanel == nil else { return }
        cancel()
        let token = generation
        isExporting = true
        message = "Copying…"
        exportTask = Task {
            defer { if generation == token { isExporting = false } }
            do {
                let data = try await FrameExporter.pasteboardData(videoURL: videoURL,
                    timestamp: frame.timestamp, processor: self.processor)
                guard !Task.isCancelled, generation == token else { return }
                guard writeClipboard(data) else {
                    message = "Could not copy frame"; return
                }
                message = "Copied"
                isExporting = false
                try await Task.sleep(nanoseconds: 2_000_000_000)
                if generation == token, message == "Copied" { message = nil }
            } catch is CancellationError { } catch {
                guard generation == token else { return }
                message = "Copy failed: \(error.localizedDescription)"
            }
        }
    }

    func exportContactSheet(videoURL: URL?, frames: [Frame], duration: Double) {
        guard let videoURL, !frames.isEmpty, !isExporting, pendingPanel == nil else { return }
        let panel = NSSavePanel()
        panel.title = "Export contact sheet"
        panel.nameFieldStringValue = videoURL.deletingPathExtension().lastPathComponent + "-contact-sheet.pdf"
        panel.canCreateDirectories = true
        let options = ContactSheetOptions(panel: panel)
        panel.accessoryView = options
        let presentationToken = generation
        pendingPanel = panel
        panel.begin { [weak self] response in
            guard let self, self.generation == presentationToken else { return }
            self.pendingPanel = nil
            guard response == .OK, let destination = panel.url else { return }
            let paper: ContactSheetPaper = options.paper.indexOfSelectedItem == 0 ? .letter : .a4
            let format: ContactSheet.Format = options.format.indexOfSelectedItem == 0 ? .pdf : .png
            self.cancel()
            let token = self.generation
            self.isExporting = true
            self.message = "Exporting contact sheet…"
            self.exportTask = Task {
                defer { if self.generation == token { self.isExporting = false } }
                do {
                    try await ContactSheet.export(videoURL: videoURL, frames: frames, duration: duration,
                        paper: paper, format: format, to: destination, processor: self.processor)
                    guard !Task.isCancelled, self.generation == token else { return }
                    self.message = "Exported: \(destination.lastPathComponent)"
                } catch is CancellationError { } catch {
                    guard self.generation == token else { return }
                    if case ContactSheetError.sheetTooLarge = error {
                        self.message = "Contact sheet is too large for PNG. Choose PDF or fewer picks."
                    } else {
                        self.message = "Contact sheet failed: \(error.localizedDescription)"
                    }
                }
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

@MainActor
private final class ContactSheetOptions: NSView {
    let paper = NSPopUpButton(frame: NSRect(x: 65, y: 38, width: 160, height: 30))
    let format = NSPopUpButton(frame: NSRect(x: 65, y: 0, width: 160, height: 30))
    private weak var panel: NSSavePanel?
    init(panel: NSSavePanel) {
        self.panel = panel
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 72))
        for (title, y) in [("Paper:", 43.0), ("Format:", 5.0)] {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 0, y: y, width: 60, height: 20)
            addSubview(label)
        }
        paper.addItems(withTitles: ["Letter", "A4"])
        format.addItems(withTitles: ["PDF", "PNG"])
        paper.setAccessibilityLabel("Paper size")
        format.setAccessibilityLabel("Contact sheet format")
        format.target = self; format.action = #selector(formatChanged)
        addSubview(paper); addSubview(format)
        formatChanged()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func formatChanged() {
        guard let panel else { return }
        let ext = format.indexOfSelectedItem == 0 ? "pdf" : "png"
        panel.allowedContentTypes = [format.indexOfSelectedItem == 0 ? .pdf : .png]
        panel.nameFieldStringValue = (panel.nameFieldStringValue as NSString).deletingPathExtension + "." + ext
    }
}
