//
//  Theme.swift
//  Still Marker
//
//  Appearance-aware color system. Supports Light / Dark / System.
//

import SwiftUI
import AppKit

// MARK: - Appearance Preference

enum AppAppearance: String, CaseIterable {
    case light
    case dark
    case system

    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    static func apply(_ appearance: AppAppearance) {
        switch appearance {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system:
            NSApp.appearance = nil
        }
    }
}

// MARK: - Theme Colors

enum Theme {
    // Background — warm off-white in light mode (system white was too clinical),
    // warm dark gray in dark mode (matches the "rainforest lushness" ethos).
    static let background = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.10, green: 0.10, blue: 0.11, alpha: 1.0)
            : NSColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1.0)  // warm off-white
    }))

    // Text hierarchy — macOS semantic labels auto-adapt to appearance
    static let text = Color(nsColor: .labelColor)
    static let textSecondary = Color(nsColor: .secondaryLabelColor)
    static let textDim = Color(nsColor: .tertiaryLabelColor)
    static let textGhost = Color(nsColor: .quaternaryLabelColor)

    // Gold accent — darker on light backgrounds for contrast
    static let gold = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.82, green: 0.70, blue: 0.36, alpha: 1.0)
            : NSColor(red: 0.60, green: 0.48, blue: 0.15, alpha: 1.0)
    }))

    static let goldDim = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.82, green: 0.70, blue: 0.36, alpha: 0.45)
            : NSColor(red: 0.60, green: 0.48, blue: 0.15, alpha: 0.40)
    }))

    // Surface fills for controls
    static let surfaceHover = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)
    }))

    static let surfaceSubtle = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.03)
            : NSColor.black.withAlphaComponent(0.03)
    }))

    // Borders for controls
    static let borderHover = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.15)
            : NSColor.black.withAlphaComponent(0.15)
    }))

    static let borderSubtle = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.10)
    }))

    // Overlays
    static let overlayScrim = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.black.withAlphaComponent(0.7)
            : NSColor.black.withAlphaComponent(0.4)
    }))

    static let toastBackground = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.black.withAlphaComponent(0.85)
            : NSColor.white.withAlphaComponent(0.95)
    }))

    // Frame card pillarbox/letterbox fill
    static let frameFill = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.10, green: 0.10, blue: 0.11, alpha: 1.0)
            : NSColor(red: 0.92, green: 0.92, blue: 0.93, alpha: 1.0)
    }))
}

// MARK: - Liquid Glass Helpers

extension View {
    /// Glass treatment for controls: Liquid Glass on macOS 26+, ultraThinMaterial fallback.
    /// Use `isActive: true` for selected/toggled states (e.g. picked frames).
    @ViewBuilder
    func glassButton(isActive: Bool = false, cornerRadius: CGFloat = 10) -> some View {
        if #available(macOS 26, *) {
            if isActive {
                self
                    .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: cornerRadius))
            } else {
                self
                    .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
            }
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}

// Shared, always-visible controls. Containers use material, never stacked glass.
struct MarkerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 14)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(Theme.text)
            .glassButton()
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

struct MarkerNotice: View {
    let message: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 20) {
            Text(message).font(.system(size: 15)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Button("Dismiss", action: dismiss).buttonStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .frame(minWidth: 64, minHeight: 44)
                .foregroundStyle(Theme.gold)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(24)
    }
}
