//
//  StillMarkerApp.swift
//  Still Marker
//
//  Created by Claude Code on 2025-01-17.
//

import SwiftUI
import AppKit
import StillMarkerCore

@main
struct StillMarkerApp: App {
    @StateObject private var viewModel = AppViewModel()

    init() {
        TempFrameStore.shared.sweepStaleSessions()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .onAppear {
                    applyStoredAppearance()
                    setDefaultWindowSize()
                }
                // Finder "Open With" -> Still Marker delivers the URL here. Routes
                // through startProcessing which cancels any in-flight extraction so
                // we don't end up loading two videos in parallel.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    viewModel.cleanupTempFiles()
                }
                .onOpenURL { url in
                    viewModel.startProcessing(videoURL: url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                // Remove default "New" menu item
            }
        }

        Settings {
            SettingsView()
        }
    }

    private func applyStoredAppearance() {
        let stored = UserDefaults.standard.string(forKey: "appearance") ?? AppAppearance.light.rawValue
        if let pref = AppAppearance(rawValue: stored) {
            AppAppearance.apply(pref)
        }
    }

    private func setDefaultWindowSize() {
        guard let screen = NSScreen.main else { return }
        let screenSize = screen.visibleFrame.size

        let windowWidth = screenSize.width * 0.85
        let windowHeight = screenSize.height * 0.85

        if let window = NSApplication.shared.windows.first {
            let newFrame = NSRect(
                x: (screenSize.width - windowWidth) / 2 + screen.visibleFrame.origin.x,
                y: (screenSize.height - windowHeight) / 2 + screen.visibleFrame.origin.y,
                width: windowWidth,
                height: windowHeight
            )
            window.setFrame(newFrame, display: true, animate: false)

            window.minSize = NSSize(width: 800, height: 600)
            window.backgroundColor = .windowBackgroundColor
        }
    }
}
