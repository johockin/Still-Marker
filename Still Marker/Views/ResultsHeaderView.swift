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

    var body: some View {
        HStack(spacing: 14) {
            Button("‹ new video", action: viewModel.resetToUpload)
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.selectedVideoURL?.lastPathComponent ?? "Video")
                    .lineLimit(1).truncationMode(.middle)
                ViewThatFits(in: .horizontal) {
                    Text(description + backendDescription)
                    Text(description)
                }.font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 4)
            Button("−") { zoom = max(100, zoom - 40) }.disabled(zoom <= 100)
                .help("Smaller thumbnails")
            Button("+") { zoom = min(320, zoom + 40) }.disabled(zoom >= 320)
                .help("Larger thumbnails")
            Picker("Format", selection: $format) {
                ForEach(ExportFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 145)
            if !viewModel.isExtractionComplete {
                Button("Cancel", action: viewModel.cancelProcessing)
                    .keyboardShortcut(".", modifiers: .command)
            }
            if isExporting {
                Button("Cancel export", action: onCancelExport)
            } else {
                if pickCount > 0 { Button("export \(pickCount) picks", action: onExportPicks) }
                Button("export all", action: onExportAll)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 20).padding(.vertical, 14)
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
