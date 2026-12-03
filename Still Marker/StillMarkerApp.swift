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
    @StateObject private var viewModel: AppViewModel

    init() {
        TempFrameStore.shared.sweepStaleSessions()
        let model = AppViewModel()
        model.restoreSession()
        _viewModel = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        WindowGroup("Deadpan") {
            ContentView(viewModel: viewModel)
                .background(WindowFramePersistence())
                .onAppear {
                    applyStoredAppearance()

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
            CommandGroup(replacing: .appInfo) {
                Button("About Deadpan") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "Deadpan",
                        .credits: NSAttributedString(string: "Pull unblinking stills from any video.\n\nOriginally Still Marker, in tribute to Chris Marker and La Jetée.")
                    ])
                }
            }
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

}
