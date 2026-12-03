import SwiftUI
import StillMarkerCore

struct FramePreviewView: View {
    @ObservedObject var viewModel: AppViewModel
    @Binding var currentIndex: Int
    @Binding var picks: [Int: Frame]
    @Binding var gear: NudgeGear
    let onBack: () -> Void
    let onExportAll: () -> Void
    let onExport: (Frame) -> Void
    let onMessage: (String) -> Void
    var onCopy: (Frame) -> Void = { _ in }
    @State private var refinedTimestamp: Double?
    @State private var refinedFrame: Frame?
    @State private var isRefining = false
    @State private var refineTask: Task<Void, Never>?
    @State private var refinementGeneration = UUID()

    private var sourceFrame: Frame? {
        guard viewModel.extractedFrames.indices.contains(currentIndex) else { return nil }
        return viewModel.extractedFrames[currentIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            FramePreviewHeader(currentFrameIndex: currentIndex, totalFrames: viewModel.extractedFrames.count,
                onBack: onBack, onExportAll: onExportAll)
                .disabled(viewModel.isReextracting)
            if let frame = refinedFrame ?? sourceFrame {
                Spacer()
                FrameNavigationView(frame: frame, isRefining: isRefining, currentFrameIndex: currentIndex,
                    totalFrames: viewModel.extractedFrames.count,
                    onPrevious: { select(currentIndex - 1) }, onNext: { select(currentIndex + 1) })
                FilmstripView(frames: viewModel.extractedFrames, currentIndex: currentIndex, onSelect: select)
                    .padding(.top, 10)
                FrameControlsView(frame: frame, refinedTimestamp: refinedTimestamp, isRefining: isRefining,
                    isPicked: picks[currentIndex] != nil, videoDuration: viewModel.videoDuration,
                    currentGear: gear, onNudge: refineByAmount, onCycleGear: { gear = gear.next() },
                    onPick: togglePick, onExport: { onExport(frame) })
                    .disabled(viewModel.isReextracting)
            }
        }
        .background(keyboard)
        .onChange(of: currentIndex) { _ in resetRefinement() }
        .onDisappear { resetRefinement() }
    }

    private var keyboard: some View {
        KeyEventHandlingView(
            onLeftArrow: { refineByAmount(-gear.tightAmount) },
            onRightArrow: { refineByAmount(gear.tightAmount) },
            onShiftLeftArrow: { refineByAmount(-gear.shiftTightAmount) },
            onShiftRightArrow: { refineByAmount(gear.shiftTightAmount) },
            onUpArrow: { refineByAmount(-gear.wideAmount) },
            onDownArrow: { refineByAmount(gear.wideAmount) },
            onEscape: onBack, onPick: togglePick, onCopy: {
                guard !viewModel.isReextracting, !isRefining, let frame = refinedFrame ?? sourceFrame else { return }
                onCopy(frame)
            })
    }

    private func select(_ index: Int) {
        guard viewModel.extractedFrames.indices.contains(index) else { return }
        resetRefinement()
        currentIndex = index
    }

    private func refineByAmount(_ amount: Double) {
        guard let source = sourceFrame, let url = viewModel.selectedVideoURL else { return }
        let current = refinedTimestamp ?? source.timestamp
        let unclamped = current + amount
        let upper = viewModel.videoDuration > 0 ? max(0, viewModel.videoDuration - 0.1) : max(0, unclamped)
        let timestamp = min(max(0, unclamped), upper)
        if timestamp == current {
            onMessage(amount < 0 ? "Beginning of video reached" : "End of video reached")
            return
        }
        refineTask?.cancel()
        let token = UUID()
        refinementGeneration = token
        let index = currentIndex
        refinedTimestamp = timestamp
        isRefining = true
        refineTask = Task { @MainActor in
            do {
                let image = try await VideoProcessor.shared.extractSingleFrame(from: url, at: timestamp)
                try Task.checkCancellation()
                let nextFrame = await Task.detached(priority: .userInitiated) {
                    Frame(id: UUID(), timestamp: timestamp, image: image)
                }.value
                guard !Task.isCancelled, refinementGeneration == token,
                      currentIndex == index, viewModel.selectedVideoURL == url else { return }
                refinedFrame = nextFrame
                isRefining = false
            } catch {
                guard !Task.isCancelled, refinementGeneration == token, currentIndex == index else { return }
                isRefining = false
                refinedTimestamp = refinedFrame?.timestamp
                if !(error is CancellationError) { onMessage("Failed to refine frame: \(error.localizedDescription)") }
            }
        }
    }

    private func resetRefinement() {
        refinementGeneration = UUID()
        refineTask?.cancel()
        refineTask = nil
        refinedTimestamp = nil
        refinedFrame = nil
        isRefining = false
    }

    private func togglePick() {
        guard !viewModel.isReextracting else { return }
        guard !isRefining else {
            onMessage("Refining frame...")
            return
        }
        guard let source = sourceFrame else { return }
        if picks[currentIndex] != nil {
            picks.removeValue(forKey: currentIndex)
            onMessage("Unpicked")
        } else {
            let frame = refinedFrame ?? source
            guard !picks.values.contains(where: { abs($0.timestamp - frame.timestamp) < 0.01 }) else { return }
            picks[currentIndex] = frame
            onMessage("Picked · \(picks.count) total")
        }
    }
}
