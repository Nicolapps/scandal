import CoreText
import SwiftUI

/// The scanner's touchscreen, drawn like the real one (its font, colors and layout), playing out
/// how to select this device: tap the user icon at the top left, then this device in the list.
/// Everything is drawn at the panel's own size in pixels, then scaled down.
struct TouchPanelIllustration: View {
    let deviceName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Step = .before

    enum Step: CaseIterable {
        /// Someone else's computer is selected.
        case before
        case tappingIcon
        case list
        case tappingRow
        /// This device is selected.
        case after

        var duration: Double {
            switch self {
            case .before: 1.4
            case .tappingIcon: TapMark.duration
            case .list: 1.0
            case .tappingRow: TapMark.duration
            case .after: 2.6
            }
        }
    }

    static let panelSize = CGSize(width: 480, height: 272)
    private static let scale: CGFloat = 0.58

    init(deviceName: String) {
        self.deviceName = deviceName
        Lato.register()
    }

    var body: some View {
        let screenSize = CGSize(width: Self.panelSize.width * Self.scale, height: Self.panelSize.height * Self.scale)
        screen
            .frame(width: Self.panelSize.width, height: Self.panelSize.height)
            .scaleEffect(Self.scale)
            .frame(width: screenSize.width, height: screenSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay {
                // Above the screen rather than in it, so a finger near the edge isn't cut off.
                tapMarks
                    .frame(width: Self.panelSize.width, height: Self.panelSize.height)
                    .scaleEffect(Self.scale)
                    .frame(width: screenSize.width, height: screenSize.height)
            }
            .padding(9)
            .background {
                // The recess around the screen.
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(white: 0.05))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.black, Color(white: 0.22)], startPoint: .top, endPoint: .bottom), lineWidth: 2)
                    }
            }
            .padding(13)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.19), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 14)
            }
            .environment(\.colorScheme, .light)
            .task { await play() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("The scanner’s screen. Tap the icon at the top left, then select “\(deviceName)” in the list.")
    }

    private func play() async {
        #if DEBUG
        if let held = ReviewDemo.heldStep {
            step = held == "after" ? .after : .list
            return
        }
        #endif
        while !Task.isCancelled {
            for next in Step.allCases {
                withAnimation(.easeInOut(duration: reduceMotion ? 0.4 : 0.25)) { step = next }
                // Slower with reduced motion, where each change is a plain crossfade.
                try? await Task.sleep(for: .seconds(next.duration * (reduceMotion ? 1.6 : 1)))
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: Screens

    /// Someone else's computer, shown only as a placeholder.
    private static let other = PanelUser(name: nil, nameWidth: 130, color: PanelColor.blue)
    private var mine: PanelUser { PanelUser(name: deviceName, color: PanelColor.red) }

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            switch step {
            case .before, .tappingIcon:
                HomeScreen(user: Self.other, profileCount: 5, isReady: false)
                    .transition(.opacity)
            case .list, .tappingRow:
                UserListScreen(
                    users: [Self.other, PanelUser(name: nil, nameWidth: 175, color: PanelColor.green),
                            PanelUser(name: nil, nameWidth: 110, color: PanelColor.blue), mine],
                    selected: step == .tappingRow ? 3 : 0
                )
                .transition(.opacity)
            case .after:
                HomeScreen(user: mine, profileCount: 1, isReady: true)
                    .transition(.opacity)
            }
        }
        .frame(width: Self.panelSize.width, height: Self.panelSize.height, alignment: .topLeading)
    }

    private var tapMarks: some View {
        ZStack(alignment: .topLeading) {
            if step == .tappingIcon {
                TapMark(isAnimated: !reduceMotion).position(x: 22, y: 18)
                    .transition(.opacity)
            }
            if step == .tappingRow {
                TapMark(isAnimated: !reduceMotion).position(x: 300, y: UserListScreen.rowCenterY(3))
                    .transition(.opacity)
            }
        }
        .frame(width: Self.panelSize.width, height: Self.panelSize.height, alignment: .topLeading)
    }
}

// MARK: - Pieces
//
// Only what the person has to find is drawn for real: the round user icon to tap, and this
// device's name. Everything else is a placeholder in the panel's colors.

private enum PanelColor {
    static let blue = Color(red: 0.24, green: 0.60, blue: 0.87)
    static let green = Color(red: 0.42, green: 0.76, blue: 0.20)
    static let red = Color(red: 0.88, green: 0.31, blue: 0.22)
    static let titleBar = LinearGradient(
        colors: [Color(red: 0.53, green: 0.55, blue: 0.75), Color(red: 0.70, green: 0.72, blue: 0.88)],
        startPoint: .top, endPoint: .bottom
    )
    static let strip = Color(red: 0.55, green: 0.58, blue: 0.76)
    static let text = Color(white: 0.27)
    static let picked = Color(red: 0.64, green: 0.89, blue: 0.93)
    static let scanBlue = Color(red: 0.19, green: 0.61, blue: 0.88)
    static let placeholder = Color(white: 0.84)
}

private enum Lato {
    private static let registered: Void = {
        let url = Bundle.main.url(forResource: "Lato-Regular", withExtension: "ttf")
            ?? Bundle.main.url(forResource: "Lato-Regular", withExtension: "ttf", subdirectory: "Fonts")
        if let url {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    static func register() { _ = registered }

    static func font(_ size: CGFloat) -> Font { .custom("Lato-Regular", fixedSize: size) }
}

private struct PanelUser {
    /// Nil for someone else's computer, drawn as a placeholder of `nameWidth`.
    var name: String?
    var nameWidth: CGFloat = 120
    var color: Color
}

/// A bar standing in for text.
private struct Placeholder: View {
    let width: CGFloat
    var height: CGFloat = 10
    var color: Color = PanelColor.placeholder

    var body: some View {
        Capsule().fill(color).frame(width: width, height: height)
    }
}

/// A user's round icon, as on the scanner.
private struct UserIcon: View {
    let user: PanelUser
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(user.color)
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: size * 0.08))
            .frame(width: size, height: size)
    }
}

/// A user's name: the real one for this device, a placeholder for the others.
private struct UserName: View {
    let user: PanelUser
    let size: CGFloat
    let color: Color
    let placeholderColor: Color

    var body: some View {
        if let name = user.name {
            Text(name)
                .font(Lato.font(size))
                .foregroundStyle(color)
                .lineLimit(1)
        } else {
            Placeholder(width: user.nameWidth, color: placeholderColor)
        }
    }
}

/// Where a finger taps. It comes down, presses in and lets go; the step it belongs to lasts
/// `duration`, so the screen changes right as the finger lifts.
private struct TapMark: View {
    /// False with reduced motion: then it only fades in and out.
    let isAnimated: Bool

    static let duration = 0.9

    private struct Touch {
        var scale = 1.0
        var opacity = 1.0
        /// How much of the fill shows: more while pressed.
        var fill = 0.45
    }

    var body: some View {
        if isAnimated {
            KeyframeAnimator(initialValue: Touch(scale: 1.25, opacity: 0)) { touch in
                mark(fill: touch.fill)
                    .scaleEffect(touch.scale)
                    .opacity(touch.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    CubicKeyframe(1, duration: 0.2)
                }
                KeyframeTrack(\.scale) {
                    // Coming down…
                    CubicKeyframe(1.1, duration: 0.3)
                    // …pressing…
                    SpringKeyframe(0.82, duration: 0.18, spring: .snappy)
                    LinearKeyframe(0.82, duration: 0.2)
                    // …and letting go.
                    SpringKeyframe(1, duration: 0.22, spring: .bouncy)
                }
                KeyframeTrack(\.fill) {
                    LinearKeyframe(0.45, duration: 0.3)
                    CubicKeyframe(0.75, duration: 0.18)
                    LinearKeyframe(0.75, duration: 0.2)
                    CubicKeyframe(0.45, duration: 0.22)
                }
            }
        } else {
            mark(fill: 0.6)
        }
    }

    private func mark(fill: Double) -> some View {
        Circle()
            .fill(.white.opacity(fill))
            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
            .frame(width: 46, height: 46)
            .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
            .allowsHitTesting(false)
    }
}

/// The screen the scanner shows first: the selected user at the top left, their profiles, and
/// the Scan button.
private struct HomeScreen: View {
    let user: PanelUser
    let profileCount: Int
    /// Whether the selected computer is there to receive scans.
    let isReady: Bool

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            profileStrip
            controls
        }
    }

    private var titleBar: some View {
        HStack(spacing: 8) {
            UserIcon(user: user, size: 28)
            UserName(user: user, size: 15, color: .white, placeholderColor: .white.opacity(0.55))
            Spacer(minLength: 12)
            Circle().fill(.white.opacity(0.55)).frame(width: 18, height: 18)
                .padding(.trailing, 14)
            Circle().fill(.white.opacity(0.55)).frame(width: 22, height: 22)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: 37)
        .background(PanelColor.titleBar)
    }

    private var profileStrip: some View {
        HStack(spacing: 0) {
            ForEach(0..<profileCount, id: \.self) { index in
                profileButton(isSelected: index == 0)
            }
            Spacer(minLength: 0)
        }
        .frame(width: TouchPanelIllustration.panelSize.width, height: 92, alignment: .leading)
        .background(PanelColor.strip)
    }

    private func profileButton(isSelected: Bool) -> some View {
        let color = isSelected ? PanelColor.placeholder : Color.white.opacity(0.4)
        return VStack(spacing: 10) {
            Circle().fill(color).frame(width: 42, height: 42)
            Placeholder(width: 50, height: 8, color: color)
        }
        .padding(.top, 13)
        .frame(width: isSelected ? 88 : 78, height: 92, alignment: .top)
        .background(isSelected ? Color(white: 0.97) : .clear)
    }

    private var controls: some View {
        let side = isReady ? PanelColor.scanBlue.opacity(0.35) : PanelColor.placeholder.opacity(0.6)
        return HStack(spacing: 0) {
            VStack(spacing: 8) {
                Circle().fill(side).frame(width: 36, height: 36)
                Circle().fill(side).frame(width: 36, height: 36)
            }
            .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 7)
                .fill(isReady ? PanelColor.scanBlue : Color(red: 0.76, green: 0.81, blue: 0.88))
                .frame(width: 292, height: 84)
                .overlay { Placeholder(width: 90, height: 16, color: .white.opacity(isReady ? 0.5 : 0.45)) }
            VStack(spacing: 8) {
                Circle().fill(side).frame(width: 36, height: 36)
                Circle().fill(side).frame(width: 36, height: 36)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
        .background(Color(white: 0.93))
    }
}

/// "Selecting a User": every computer added to the scanner, the selected one in cyan.
private struct UserListScreen: View {
    let users: [PanelUser]
    let selected: Int

    static let titleHeight: CGFloat = 40
    static let listTop: CGFloat = 46
    static let rowHeight: CGFloat = 36

    static func rowCenterY(_ index: Int) -> CGFloat {
        listTop + rowHeight * (CGFloat(index) + 0.5)
    }

    var body: some View {
        VStack(spacing: 0) {
            Placeholder(width: 130, color: .white.opacity(0.55))
                .frame(height: Self.titleHeight)
                .frame(maxWidth: .infinity)
                .background(PanelColor.titleBar)

            VStack(spacing: 0) {
                ForEach(Array(users.enumerated()), id: \.offset) { index, user in
                    row(user, isSelected: index == selected, isLast: index == users.count - 1)
                }
            }
            .frame(width: 376, height: TouchPanelIllustration.panelSize.height - Self.listTop, alignment: .top)
            .background(.white)
            .padding(.top, Self.listTop - Self.titleHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.91))
    }

    private func row(_ user: PanelUser, isSelected: Bool, isLast: Bool) -> some View {
        HStack(spacing: 10) {
            UserIcon(user: user, size: 30)
            UserName(user: user, size: 15, color: PanelColor.text,
                     placeholderColor: isSelected ? .white.opacity(0.7) : PanelColor.placeholder)
            Spacer(minLength: 0)
        }
        .padding(.leading, 20)
        .frame(height: Self.rowHeight)
        .background(isSelected ? PanelColor.picked : .white)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Color(white: 0.85))
                    .frame(height: 1)
                    .padding(.leading, 17)
                    .padding(.trailing, 10)
            }
        }
    }
}

#Preview {
    TouchPanelIllustration(deviceName: "John’s iPhone")
        .padding(40)
}
