#if DEBUG
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Debug only: a made-up paired scanner and device name, to take screenshots of the screens that
/// show the device's name (for the user-assigned device name entitlement request) in the
/// simulator. Nothing is saved and nothing connects.
///
/// Launch with `-ReviewDemo setup` (the whole setup, simulated; `-ReviewDemoPickSeconds 20` sets
/// how long the "Select this device" screen stays), `-ReviewDemo pick` (that screen alone),
/// `-ReviewDemo found`, `ready`, `pages`, `scanning`, `preview` (App Store screenshots),
/// `-ReviewDemo settings` or
/// `-ReviewDemo statusLabels` (every state of the toolbar's scanner status), and
/// optionally `-ReviewDemoStep list` or `-ReviewDemoStep after` to hold the touch panel animation
/// on one step.
enum ReviewDemo: String {
    /// The whole setup: the scanner shows up, tapping it "adds" this device, the "Select this
    /// device" screen plays, then the scanner is ready.
    case setup
    case pick
    /// Setup, with the scanner already found ("Select Your Scanner").
    case found
    /// The main screen, connected, with nothing scanned yet.
    case ready
    /// Made-up scanned pages (see `ReviewDemoPages`).
    case pages
    /// Scanning, with a few pages in already.
    case scanning
    /// The pages, with one open in the preview.
    case preview
    case settings
    /// Every state of the scanner status in the toolbar.
    case statusLabels

    @MainActor
    static var deviceName: String {
        #if os(macOS)
        return "John’s MacBook Pro"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "John’s iPad" : "John’s iPhone"
        #endif
    }
    static let scanner = ScannerInfo(ip: "192.168.1.20", name: "iX1600-A1B2C3D4", model: "ScanSnap iX1600", serial: "REVIEWDEMO", mac: "")

    static var current: ReviewDemo? {
        UserDefaults.standard.string(forKey: "ReviewDemo").flatMap(ReviewDemo.init)
    }

    /// With `-ReviewDemoAutoplay YES`, the simulated setup plays by itself, for recording a
    /// video: it picks the scanner, and opens Settings once the scanner is ready.
    static var autoplay: Bool {
        UserDefaults.standard.bool(forKey: "ReviewDemoAutoplay")
    }

    /// How long the simulated setup waits on the "Select this device" screen: two plays of the
    /// animation by default.
    static var pickSeconds: Double {
        let seconds = UserDefaults.standard.double(forKey: "ReviewDemoPickSeconds")
        return seconds > 0 ? seconds : 14
    }

    #if os(macOS)
    /// With `-ReviewDemoWindowSize 1100x720`, the window's content takes that size, for
    /// screenshots at the App Store's sizes; `-ReviewDemoAppearance light` (or `dark`) sets the
    /// appearance.
    @MainActor
    static func sizeWindow() {
        guard current != nil,
              let size = UserDefaults.standard.string(forKey: "ReviewDemoWindowSize")?.split(separator: "x").compactMap({ Double($0) }),
              size.count == 2
        else { return }
        if let style = UserDefaults.standard.string(forKey: "ReviewDemoAppearance") {
            NSApp.appearance = NSAppearance(named: style == "dark" ? .darkAqua : .aqua)
        }
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }) ?? NSApp.mainWindow
            else { return }
            window.setContentSize(NSSize(width: size[0], height: size[1]))
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Puts the Settings window over the main window's right side, for one screenshot of both.
    @MainActor
    static func placeSettingsWindow() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }
            guard let main, let settings = NSApp.windows.first(where: { $0 != main && $0.isVisible && $0.canBecomeKey })
            else { return }
            settings.setFrameTopLeftPoint(NSPoint(x: main.frame.maxX - settings.frame.width + 120, y: main.frame.maxY - 60))
            settings.makeKeyAndOrderFront(nil)
        }
    }
    #endif

    /// The touch panel step to hold, if any.
    static var heldStep: String? {
        UserDefaults.standard.string(forKey: "ReviewDemoStep")
    }
}

import SwiftUI

/// Every state of the toolbar's scanner status, in light and dark.
struct StatusLabelGallery: View {
    private struct Sample: Identifiable {
        let state: String
        var color: Color = .green
        var isScanning = false
        var isReady = false
        var id: String { state }
    }

    // The same states and colors as `AppModel.statusSummary`.
    private let samples = [
        Sample(state: "Ready", isReady: true),
        Sample(state: "Scanning", isScanning: true),
        Sample(state: "Connecting…", color: .gray),
        Sample(state: "Waiting for you", color: .orange),
        Sample(state: "Can’t connect", color: .orange),
    ]

    var body: some View {
        VStack(spacing: 0) {
            column.environment(\.colorScheme, .light)
            column.environment(\.colorScheme, .dark)
        }
        .ignoresSafeArea()
    }

    /// Starts and stops scanning every few seconds, to see the light fade in and out.
    private struct Toggling: View {
        @State private var isScanning = false

        var body: some View {
            HStack {
                Text(isScanning ? "Starts and stops (scanning)" : "Starts and stops (ready)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 170, alignment: .trailing)
                ScannerStatusBadge(name: "iX1600", state: isScanning ? "Scanning" : "Ready", color: .green,
                                   isScanning: isScanning, isReady: !isScanning)
                    .frame(width: 210, alignment: .leading)
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(isScanning ? 4.5 : 2))
                    isScanning.toggle()
                }
            }
        }
    }

    private var column: some View {
        VStack(spacing: 6) {
            Toggling()
            ForEach(samples) { sample in
                HStack {
                    Text(sample.state)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 170, alignment: .trailing)
                    ScannerStatusBadge(name: "iX1600", state: sample.state, color: sample.color,
                                       isScanning: sample.isScanning, isReady: sample.isReady)
                        .frame(width: 210, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackdrop)
    }
}
#endif
