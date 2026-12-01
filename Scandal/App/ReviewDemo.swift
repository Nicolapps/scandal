#if DEBUG
import Foundation

/// Debug only: a made-up paired scanner and device name, to take screenshots of the screens that
/// show the device's name (for the user-assigned device name entitlement request) in the
/// simulator. Nothing is saved and nothing connects.
///
/// Launch with `-ReviewDemo pick` (the "Pick this device" screen), `-ReviewDemo settings` or
/// `-ReviewDemo statusLabels` (every state of the toolbar's scanner status), and
/// optionally `-ReviewDemoStep list` or `-ReviewDemoStep after` to hold the touch panel animation
/// on one step.
enum ReviewDemo: String {
    case pick
    case settings
    /// Every state of the scanner status in the toolbar.
    case statusLabels

    static let deviceName = "John’s iPhone"
    static let scanner = ScannerInfo(ip: "192.168.1.20", name: "iX1600-A1B2C3D4", model: "ScanSnap iX1600", serial: "REVIEWDEMO", mac: "")

    static var current: ReviewDemo? {
        UserDefaults.standard.string(forKey: "ReviewDemo").flatMap(ReviewDemo.init)
    }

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
