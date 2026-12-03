//
//  FramePreviewComponents.swift
//  Still Marker
//
//  Preview header and frame navigation.
//

import SwiftUI
import StillMarkerCore

// MARK: - Frame Preview Header Component

struct FramePreviewHeader: View {
    let currentFrameIndex: Int
    let totalFrames: Int
    let onBack: () -> Void
    let onExportAll: () -> Void

    @State private var backHovered = false
    @State private var exportHovered = false

    var body: some View {
        HStack {
            Button(action: onBack) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .medium))
                    Text("grid")
                        .font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(backHovered ? Theme.text : Theme.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassButton(cornerRadius: 8)
            }
            .buttonStyle(PlainButtonStyle())
            .onHover { backHovered = $0 }

            Spacer()

            Text("\(currentFrameIndex + 1) of \(totalFrames)")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textDim)

            Spacer()

            Button(action: onExportAll) {
                Text("export all")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(exportHovered ? Theme.gold : Theme.goldDim)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassButton(cornerRadius: 8)
            }
            .buttonStyle(PlainButtonStyle())
            .onHover { exportHovered = $0 }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(height: 56)
    }
}

// MARK: - Frame Navigation View Component

struct FrameNavigationView: View {
    let frame: Frame
    let isRefining: Bool
    let currentFrameIndex: Int
    let totalFrames: Int
    let onPrevious: () -> Void
    let onNext: () -> Void

    @State private var prevHovered = false
    @State private var nextHovered = false
    @State private var loadedImage: NSImage?
    @State private var loadedFrameID: UUID?

    private var prevButtonOpacity: Double {
        currentFrameIndex <= 0 ? 0.2 : (prevHovered ? 0.9 : 0.6)
    }

    private var nextButtonOpacity: Double {
        currentFrameIndex >= totalFrames - 1 ? 0.2 : (nextHovered ? 0.9 : 0.6)
    }

    var body: some View {
        HStack(spacing: 0) {
            Spacer()
                .frame(maxWidth: .infinity)
                .layoutPriority(1)

            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .frame(width: 56, height: 56)
                    .glassButton(cornerRadius: 12)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(currentFrameIndex <= 0)
            .opacity(prevButtonOpacity)
            .onHover { prevHovered = $0 }

            Spacer()
                .frame(maxWidth: .infinity)
                .layoutPriority(2)

            ZStack {
                let image = loadedFrameID == frame.id ? (loadedImage ?? frame.thumbnail) : frame.thumbnail
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .layoutPriority(3)
            .task(id: frame.id) {
                let frameID = frame.id
                let decoded = await Task.detached(priority: .userInitiated) { frame.image }.value
                guard !Task.isCancelled, frame.id == frameID else { return }
                loadedImage = decoded
                loadedFrameID = frameID
            }

            Spacer()
                .frame(maxWidth: .infinity)
                .layoutPriority(2)

            Button(action: onNext) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .frame(width: 56, height: 56)
                    .glassButton(cornerRadius: 12)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(currentFrameIndex >= totalFrames - 1)
            .opacity(nextButtonOpacity)
            .onHover { nextHovered = $0 }

            Spacer()
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
        }
    }
}
