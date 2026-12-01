import SwiftUI

/// The scanner's name with its state, for the top of the page grid. When all is well it's just
/// the name and a green dot; other states add a word. While scanning, a band of light goes up and
/// down around the dot, like the scanner's light.
struct ScannerStatusLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.statusSummary
        ScannerStatusBadge(
            name: model.scanner?.shortModel ?? "Scanner",
            accessibilityName: model.scanner?.model ?? "Scanner",
            state: summary.text,
            color: summary.color,
            isScanning: model.isScanning,
            isReady: model.connection == .ready
        )
    }
}

/// What `ScannerStatusLabel` draws, from plain values, so every state can be shown.
struct ScannerStatusBadge: View {
    let name: String
    var accessibilityName: String?
    let state: String
    let color: Color
    let isScanning: Bool
    let isReady: Bool

    var body: some View {
        HStack(spacing: 7) {
            StatusLight(color: color, isScanning: isScanning)
                .frame(width: 14, height: 14)
            Text(name)
                .fontWeight(.semibold)
            if showsStateText {
                Text(state)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .animation(.easeInOut(duration: 0.25), value: isScanning)
        .animation(.easeInOut(duration: 0.25), value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(accessibilityName ?? name), \(state)")
    }

    /// Ready speaks for itself through the green dot; scanning through the light.
    private var showsStateText: Bool {
        !isScanning && !isReady
    }
}

/// The status dot, drawn by the `statusLight` Metal shader: a disc in its color, with the
/// scanner's light going around it while scanning. It draws a little beyond its frame, for the
/// glow.
struct StatusLight: View {
    let color: Color
    let isScanning: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When scanning last started or stopped, to fade the light in and out.
    @State private var changed = Date.distantPast
    /// Whether the light is drawn frame by frame: while scanning and during the fade-out after.
    @State private var isAnimating = false

    /// One pass of the light over the dot, then a pause before the next.
    private static let pass: Double = 1.1
    private static let pause: Double = 0.9
    private static var period: Double { pass + pause }
    /// How much brighter than white the light's core gets on HDR screens.
    private static let headroom: Float = 3
    private static let fade: Double = 0.3
    /// How far the drawing extends around the dot, for the glow.
    private static let overflow: CGFloat = 1.8

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            TimelineView(.animation(paused: !isAnimating)) { context in
                let now = context.date.timeIntervalSinceReferenceDate
                let faded = min(1, context.date.timeIntervalSince(changed) / Self.fade)
                let strength = isScanning ? faded : 1 - faded
                // Reduce Motion: the band stays across the middle and gently brightens and dims.
                let (angle, level) = reduceMotion
                    ? (0.0, 0.35 + 0.3 * (1 + sin(now * 2 * .pi / Self.period)) / 2)
                    : Self.orbit(at: now)
                let canvas = side * Self.overflow
                Rectangle()
                    .fill(.white)
                    .frame(width: canvas, height: canvas)
                    .colorEffect(ShaderLibrary.statusLight(
                        .float2(canvas, canvas),
                        .float(side / 2),
                        .color(color),
                        .float(angle),
                        .float(strength * level),
                        .float(colorScheme == .dark ? 1 : 0.5),
                        .float(Float(now.truncatingRemainder(dividingBy: 1000))),
                        .float(Self.headroom)
                    ))
                    // Extended range, so the band's core can be brighter than white on HDR screens.
                    .drawingGroup(opaque: false, colorMode: .extendedLinear)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .allowedDynamicRange(.high)
        // The light fades in and out by itself; SwiftUI's crossfade of the extended-range layer
        // would flash white.
        .transaction { $0.animation = nil }
        .onChange(of: isScanning) { changed = Date() }
        .task(id: isScanning) {
            // Start drawing frame by frame when scanning starts; stop once the light has faded
            // out after it ends (the task is cancelled if scanning starts again meanwhile).
            if isScanning {
                isAnimating = true
            } else if isAnimating {
                try? await Task.sleep(for: .seconds(Self.fade))
                if !Task.isCancelled { isAnimating = false }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The light's angle, from -π/2 (the band at the top edge) steadily to π/2 (the bottom edge),
    /// and how bright it is. Each pass fades in as it comes over the top and out as it leaves at
    /// the bottom, afterglow included, so the dot is plain during the pause and nothing jumps when
    /// the next pass starts.
    private static func orbit(at time: TimeInterval) -> (angle: Double, level: Double) {
        let t = time.truncatingRemainder(dividingBy: period)
        guard t < pass else { return (.pi / 2, 0) }
        let u = t / pass
        let level = smoothstep(0, 0.15, u) * (1 - smoothstep(0.7, 1, u))
        return (-.pi / 2 + u * .pi, level)
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
