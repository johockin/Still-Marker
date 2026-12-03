import SwiftUI
import StillMarkerCore

struct TheaterView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var displayedIndex: Int = 0
    @State private var displayedImage: NSImage?
    @State private var loadedFrameID: UUID?

    /// Seconds per frame in theater. ~1.5s feels contemplative, not flickery.
    /// Independent of how fast extraction is actually running.
    private static let secondsPerFrame: Double = 1.5

    /// Always derive from state — never store displayed frame separately. Avoids
    /// race between .onAppear and view-body evaluation.
    private var displayedFrame: Frame? {
        let frames = viewModel.extractedFrames
        guard !frames.isEmpty else { return nil }
        return frames[min(displayedIndex, frames.count - 1)]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // The frame itself, full-bleed with breathing room.
            if let frame = displayedFrame {
                let image = loadedFrameID == frame.id ? (displayedImage ?? frame.thumbnail) : frame.thumbnail
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(.horizontal, 48)
                    .padding(.vertical, 64)
                    .id(frame.id)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.5), value: frame.id)
            }

            // Top row: filename + frame counter
            VStack {
                HStack {
                    if let url = viewModel.selectedVideoURL {
                        Text(url.lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.35))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    let total = viewModel.extractedFrames.count
                    let shownIdx = min(displayedIndex + 1, total)
                    Text(viewModel.isExtractionComplete
                         ? "\(shownIdx) of \(total)"
                         : "\(shownIdx) of \(total)+ extracting…")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
                Spacer()
            }

            // Current frame's timecode, bottom-left
            if let frame = displayedFrame {
                VStack {
                    Spacer()
                    HStack {
                        Text(frame.formattedTimestamp)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.leading, 24)
                            .padding(.bottom, 24)
                        Spacer()
                    }
                }
            }

            // Hint, bottom-right — viewing only, esc to grid
            VStack {
                Spacer()
                HStack(spacing: 14) {
                    Spacer()
                    Button("Cancel", action: viewModel.cancelProcessing)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.42))
                        .keyboardShortcut(".", modifiers: .command)
                    Text("Esc to grid")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.28))
                }
                .padding(.trailing, 24)
                .padding(.bottom, 24)
            }

            // Thin progress at the very bottom (extraction progress, not display progress)
            VStack {
                Spacer()
                Rectangle()
                    .fill(.white.opacity(0.06))
                    .frame(height: 2)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(Color(red: 0.85, green: 0.7, blue: 0.35))
                                .frame(width: geo.size.width * CGFloat(viewModel.processingProgress))
                                .animation(.easeOut(duration: 0.2), value: viewModel.processingProgress)
                        }
                    }
            }
            .ignoresSafeArea(edges: .bottom)

            // Keyboard input layer (invisible). Esc only — no picking from theater.
            KeyEventHandlingView(
                onLeftArrow: {},
                onRightArrow: {},
                onShiftLeftArrow: {},
                onShiftRightArrow: {},
                onUpArrow: {},
                onDownArrow: {},
                onEscape: { viewModel.state = .results },
                onPick: {} // disabled in theater
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
        .task(id: displayedFrame?.id) {
            guard let frame = displayedFrame else {
                displayedImage = nil
                loadedFrameID = nil
                return
            }
            let frameID = frame.id
            let decoded = await Task.detached(priority: .userInitiated) { frame.image }.value
            guard !Task.isCancelled, displayedFrame?.id == frameID else { return }
            displayedImage = decoded
            loadedFrameID = frameID
        }
        .task(id: "theater-pacing") {
            // Drive paced advancement. .task is cancelled automatically when view goes
            // away (e.g., transition to .results). The id pins the task to this view's
            // lifecycle so it doesn't get recreated on every body evaluation.
            await runPacingLoop()
        }
    }

    private func runPacingLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(Self.secondsPerFrame * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { advance() }
        }
    }

    private func advance() {
        let count = viewModel.extractedFrames.count
        if displayedIndex + 1 < count {
            displayedIndex += 1
        } else if viewModel.isExtractionComplete {
            // Caught up + extraction done. Hand off to grid.
            withAnimation(.easeInOut(duration: 0.4)) {
                viewModel.state = .results
            }
        }
        // Else: hold on current frame, wait for more to be extracted.
    }
}