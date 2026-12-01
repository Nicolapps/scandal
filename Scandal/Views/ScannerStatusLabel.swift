import SwiftUI

/// The scanner's name with its state, for the top of the page grid. When all is well it's just
/// the name and a green dot; other states add a word. While scanning, a light bar sweeps over it
/// like the one inside the scanner.
struct ScannerStatusLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.statusSummary
        HStack(spacing: 6) {
            if !model.isScanning {
                StatusDot(color: summary.color)
                    .transition(.scale.combined(with: .opacity))
            }
            Text(model.scanner?.shortModel ?? "Scanner")
                .fontWeight(.semibold)
            if showsStateText {
                Text(summary.text)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .overlay {
            if model.isScanning {
                ScanLight()
                    .clipShape(Capsule())
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.isScanning)
        .animation(.easeInOut(duration: 0.25), value: summary.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.scanner?.model ?? "Scanner"), \(summary.text)")
    }

    /// Ready speaks for itself through the green dot; scanning through the light.
    private var showsStateText: Bool {
        !model.isScanning && model.connection != .ready
    }
}

/// A thin, bright line with a soft glow and a fading trail, sweeping down and back up like the
/// scanner's light bar passing over a sheet.
private struct ScanLight: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period: Double = 1.6
    private static let glow = Color(red: 0.35, green: 1.0, blue: 0.55)

    var body: some View {
        GeometryReader { proxy in
            if reduceMotion {
                // A gentle glow instead of a moving line.
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let level = 0.15 + 0.15 * (1 + sin(t * 2 * .pi / Self.period)) / 2
                    Capsule().fill(Self.glow.opacity(level))
                }
            } else {
                TimelineView(.animation) { context in
                    let height = proxy.size.height
                    let (position, goingDown) = Self.sweep(at: context.date.timeIntervalSinceReferenceDate)
                    // Overshoot slightly so the line fully leaves the label at each end.
                    let y = -4 + position * (height + 8)
                    ZStack(alignment: .top) {
                        // The trail: the part of the label the light just passed over glows faintly.
                        LinearGradient(
                            colors: [Self.glow.opacity(0), Self.glow.opacity(0.28)],
                            startPoint: goingDown ? .top : .bottom,
                            endPoint: goingDown ? .bottom : .top
                        )
                        .frame(height: 14)
                        .offset(y: goingDown ? y - 14 : y)
                        // The beam itself: a white-hot core in a colored halo.
                        Rectangle()
                            .fill(Self.glow)
                            .frame(height: 3)
                            .blur(radius: 2.5)
                            .offset(y: y - 1.5)
                        Rectangle()
                            .fill(.white)
                            .frame(height: 1)
                            .shadow(color: Self.glow, radius: 3)
                            .offset(y: y - 0.5)
                    }
                    .frame(width: proxy.size.width, height: height, alignment: .top)
                    .blendMode(.plusLighter)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where the line is, from 0 (top) to 1 (bottom), and which way it's moving. It eases at each
    /// end, the way a carriage slows down to reverse.
    private static func sweep(at time: TimeInterval) -> (position: Double, goingDown: Bool) {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let goingDown = phase < 0.5
        let half = goingDown ? phase * 2 : (phase - 0.5) * 2
        let eased = (1 - cos(half * .pi)) / 2
        return (goingDown ? eased : 1 - eased, goingDown)
    }
}
