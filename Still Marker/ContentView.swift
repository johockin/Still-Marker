import SwiftUI
import StillMarkerCore

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Group {
        switch viewModel.state {
        case .upload:
            UploadProcessingView(viewModel: viewModel)
        case .processing:
            // Theatrical view kicks in once the first frame is extracted.
            // Until then, the eye-icon "Analyzing..." view is shown.
            if viewModel.extractedFrames.isEmpty {
                UploadProcessingView(viewModel: viewModel)
            } else {
                TheaterView(viewModel: viewModel)
            }
        case .results:
            ResultsView(viewModel: viewModel)
                .id(viewModel.selectedVideoURL)
        }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { FirstRunLegend().background(Theme.background) }
        .animation(.easeInOut(duration: 0.35), value: viewModel.state)
    }
}
