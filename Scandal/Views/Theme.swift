import SwiftUI

/// Concentric bands in shades of white spreading from the view they're the background of, like
/// the rings around a device in AirDrop. Use as `.background { WaveRings() }` on the device: the
/// rings stay centered on it and reach past its frame. `isPulsing` sends a soft white ring
/// outwards every few seconds (not with Reduce Motion).
struct WaveRings: View {
    var isPulsing = false
    /// How far the outermost band reaches from the center.
    var reach: CGFloat = 1100

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bandCount = 9
    private static let innerRadius: CGFloat = 52

    var body: some View {
        ZStack {
            ForEach((0..<Self.bandCount).reversed(), id: \.self) { index in
                let fraction = CGFloat(index + 1) / CGFloat(Self.bandCount)
                let radius = Self.innerRadius + (reach - Self.innerRadius) * pow(fraction, 1.35)
                Circle()
                    .fill(bandColor(index))
                    .overlay(Circle().strokeBorder(edgeColor, lineWidth: 1))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.035), radius: 7, y: 3)
                    .frame(width: radius * 2, height: radius * 2)
            }
            if isPulsing && !reduceMotion {
                TimelineView(.animation) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<2, id: \.self) { ring in
                            let phase = (time / 6 + Double(ring) / 2).truncatingRemainder(dividingBy: 1)
                            Circle()
                                .strokeBorder(pulseColor, lineWidth: 2)
                                .frame(width: reach * 2 * phase, height: reach * 2 * phase)
                                .opacity(phase < 0.1 ? phase * 10 : 1 - phase)
                        }
                    }
                }
            }
        }
        .frame(width: reach * 2, height: reach * 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var edgeColor: Color {
        colorScheme == .dark ? .white.opacity(0.04) : .white.opacity(0.9)
    }

    private var pulseColor: Color {
        colorScheme == .dark ? .white.opacity(0.22) : .white
    }

    /// Index 0 is the innermost band, the lightest one.
    private func bandColor(_ index: Int) -> Color {
        let t = Double(index) / Double(Self.bandCount - 1)
        return colorScheme == .dark ? Color(white: 0.16 - 0.09 * t) : Color(white: 0.995 - 0.1 * t)
    }
}

/// The color outside the outermost ring, filling the whole screen.
struct WaveBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        (colorScheme == .dark ? Color(white: 0.06) : Color(white: 0.885))
            .ignoresSafeArea()
    }
}

/// A scanner's product picture, faded and without color when it can't be reached.
struct ScannerPicture: View {
    var model: String?
    var isDimmed = false

    var body: some View {
        Image(ScannerInfo.imageName(model: model))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .saturation(isDimmed ? 0 : 1)
            .opacity(isDimmed ? 0.5 : 1)
            .accessibilityHidden(true)
    }
}

/// The small colored dot next to a scanner's state.
struct StatusDot: View {
    var color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// Closes a sheet. On iOS and macOS 26 it's the system's checkmark button.
struct DoneButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Button(role: .confirm, action: action)
        } else {
            Button("Done", action: action)
        }
    }
}

extension Color {
    // Icon backgrounds that keep white symbols readable in light and dark mode. The system
    // colors get lighter in dark mode, which washes the symbols out.
    static let iconGreen = Color(red: 0.16, green: 0.60, blue: 0.28)
    static let iconBlue = Color(red: 0.0, green: 0.45, blue: 0.95)
    static let iconIndigo = Color(red: 0.34, green: 0.33, blue: 0.82)
    static let iconGray = Color(white: 0.45)
}

extension View {
    /// Liquid Glass on iOS and macOS 26, a material capsule before.
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    #if os(iOS)
    /// A bar of controls along the bottom, over content that may scroll under it. On iOS 26 the
    /// system blurs what scrolls under the bar; before, the bar gets the material of the system's
    /// bars when `overScrollingContent`. Either way, nothing shows through the buttons' labels.
    @ViewBuilder
    func bottomBar<Content: View>(overScrollingContent: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, content: content)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                content()
                    .frame(maxWidth: .infinity)
                    .background {
                        if overScrollingContent {
                            Rectangle().fill(.bar).ignoresSafeArea()
                                .overlay(alignment: .top) { Divider() }
                        }
                    }
            }
        }
    }
    #endif

    /// The white rounded card used for settings and tips.
    func card() -> some View {
        background(.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
}

extension AppModel {
    /// The SF Symbol of this device.
    var deviceSymbol: String {
        switch deviceKind {
        case "Mac": "macbook"
        case "iPad": "ipad"
        default: "iphone"
        }
    }

    /// What the scanner is doing, in a word or two, with its dot color.
    var statusSummary: (text: String, color: Color) {
        if isScanning { return ("Scanning", .green) }
        switch connection {
        case .connecting: return ("Connecting…", .gray)
        case .waitingForSelection: return ("Waiting for you", .orange)
        case .unavailable: return ("Can’t connect", .orange)
        case .ready: return ("Ready", .green)
        }
    }
}
