import SwiftUI
import StillMarkerCore

struct ResultsHeaderView: View {
    @ObservedObject var viewModel: AppViewModel
    let pickCount: Int
    @Binding var zoom: Double
    @Binding var format: ExportFormat
    let isExporting: Bool
    let onExportPicks: () -> Void
    let onExportAll: () -> Void
    let onCancelExport: () -> Void
    var onDensity: (ExtractionDensity) -> Void = { _ in }
    var onContactSheet: () -> Void = {}

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { identity; actions }
            VStack(alignment: .leading, spacing: 14) {
                identity
                controls
                exports
            }
        }
        .buttonStyle(MarkerButtonStyle())
        .font(.system(size: 15))
        .foregroundStyle(Theme.text)
        .padding(20)
    }

    private var identity: some View {
        HStack(spacing: 16) {
            Button(action: viewModel.resetToUpload) {
                Label("New video", systemImage: "chevron.left")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(viewModel.selectedVideoURL?.lastPathComponent ?? "Video")
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                ViewThatFits(in: .horizontal) {
                    Text(description + backendDescription)
                    Text(description)
                }.font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) { controls; exports }
    }
    private var controls: some View {
        HStack(spacing: 10) {
            Button("−") { zoom = max(100, zoom - 40) }.disabled(zoom <= 100)
                .help("Smaller thumbnails").accessibilityLabel("Smaller thumbnails")
            Button("+") { zoom = min(320, zoom + 40) }.disabled(zoom >= 320)
                .help("Larger thumbnails").accessibilityLabel("Larger thumbnails")
            DensitySelector(selection: Binding(get: { viewModel.extractionDensity }, set: onDensity))
                .disabled(!viewModel.isExtractionComplete || viewModel.isReextracting || isExporting)
            Picker("Format", selection: $format) {
                ForEach(ExportFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.large).frame(width: 130)
            if viewModel.isReextracting { ProgressView().controlSize(.small).help("Updating frames…") }
        }.fixedSize(horizontal: true, vertical: false)
    }
    private var exports: some View {
        HStack(spacing: 10) {
            if !viewModel.isExtractionComplete {
                Button("Cancel", action: viewModel.cancelProcessing)
                    .keyboardShortcut(".", modifiers: .command)
            }
            if isExporting {
                Button("Cancel export", action: onCancelExport)
            } else {
                if pickCount > 0 { Button("Export \(pickCount) picks", action: onExportPicks) }
                Button("Export all", action: onExportAll)
                Button("Export contact sheet…", action: onContactSheet)
            }
        }.disabled(viewModel.isReextracting)
         .fixedSize(horizontal: true, vertical: false)
    }

    private var backendDescription: String {
        viewModel.lastBackendUsed.map { $0 == .ffmpeg ? " · FFmpeg" : " · AVFoundation" } ?? ""
    }

    private var description: String {
        let summary = ResultsPresentation.gridDescription(frameCount: viewModel.extractedFrames.count,
            interval: viewModel.extractionInterval, duration: viewModel.videoDuration)
        return summary
    }
}
