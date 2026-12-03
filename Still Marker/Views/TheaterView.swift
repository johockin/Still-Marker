import SwiftUI
import StillMarkerCore

struct TheaterView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var displayedImage: NSImage?
    @State private var loadedFrameID: UUID?
    @State private var bloomID: UUID?

    private var displayedFrame: Frame? {
        let frames = viewModel.extractedFrames
        let index = viewModel.theater.scrubIndex
        return frames.indices.contains(index) ? frames[index] : nil
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            TheaterScene(frames: viewModel.extractedFrames, transport: viewModel.theater,
                         image: loadedFrameID == displayedFrame?.id ? displayedImage : nil,
                         filename: viewModel.selectedVideoURL?.lastPathComponent ?? "",
                         progress: viewModel.processingProgress, picks: viewModel.theatricalPicks,
                         bloomID: bloomID,
                         remaining: viewModel.theater.estimatedSecondsRemaining(
                            elapsed: context.date.timeIntervalSince(viewModel.extractionStartedAt),
                            progress: viewModel.processingProgress),
                         pick: pick, cancel: viewModel.cancelProcessing)
        }
        .overlay {
            KeyEventHandlingView(
                onLeftArrow: { viewModel.theater.scrub(by: -1) },
                onRightArrow: { viewModel.theater.scrub(by: 1) },
                onShiftLeftArrow: { viewModel.theater.scrub(by: -1) },
                onShiftRightArrow: { viewModel.theater.scrub(by: 1) },
                onUpArrow: {}, onDownArrow: {},
                onEscape: { withAnimation(.easeInOut(duration: 0.35)) { viewModel.state = .results } },
                onPick: pickCurrent,
                onSpace: { pickCurrent(); viewModel.theater.togglePause() })
                .frame(width: 0, height: 0).allowsHitTesting(false)
        }
        .task(id: displayedFrame?.id) {
            guard let frame = displayedFrame else { return }
            let decoded = await Task.detached(priority: .userInitiated) { frame.image }.value
            guard !Task.isCancelled, displayedFrame?.id == frame.id else { return }
            displayedImage = decoded
            loadedFrameID = frame.id
        }
        .task(id: bloomID) {
            guard bloomID != nil else { return }
            do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { bloomID = nil }
        }
    }
    private func pickCurrent() {
        if let frame = displayedFrame { pick(frame) }
    }
    private func pick(_ frame: Frame) {
        viewModel.addTheatricalPick(frame)
        withAnimation(.easeOut(duration: 0.15)) { bloomID = frame.id }
    }
}
