import SwiftUI

/// What you see when nothing has been scanned yet: the scanner, its state, and the scan settings.
struct StatusView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.colorModeKey) private var colorMode = ColorMode.color
    @AppStorage(Preferences.resolutionKey) private var resolution = Resolution.high
    @State private var isConfirmingForget = false

    private var isUnavailable: Bool {
        if case .unavailable = model.connection { true } else { false }
    }

    var body: some View {
        Group {
            if model.connection == .waitingForSelection {
                ChooseOnScannerView()
            } else {
                home
            }
        }
        .confirmationDialog("Use a different scanner?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget \(model.scanner?.shortModel ?? "Scanner")", role: .destructive) { model.forgetScanner() }
        } message: {
            Text("Scandal forgets this scanner and looks for others.")
        }
    }

    private var home: some View {
        ZStack {
            WaveBackdrop()
            VStack(spacing: 0) {
                ScannerPicture(model: model.scanner?.model, isDimmed: isUnavailable)
                    .frame(maxWidth: 280, minHeight: 80, maxHeight: 230)
                    .background { WaveRings(isPulsing: model.connection == .connecting) }
                    .overlay(alignment: .bottomTrailing) {
                        if isUnavailable { unavailableBadge }
                    }
                    .padding(.top, 24)
                nameMenu
                    .padding(.top, 16)
                HStack(spacing: 7) {
                    StatusDot(color: model.statusSummary.color)
                    Text(model.statusSummary.text)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .padding(.top, 8)
                Spacer(minLength: 24)
                if isUnavailable {
                    thingsToTry
                } else {
                    scanSettings
                }
                #if os(macOS)
                macAction
                    .padding(.top, 24)
                #endif
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }

    // MARK: Pieces

    /// The scanner's name. A menu, so a different scanner can be set up.
    private var nameMenu: some View {
        Menu {
            Button("Use a Different Scanner…", systemImage: "arrow.triangle.2.circlepath") {
                isConfirmingForget = true
            }
        } label: {
            HStack(spacing: 7) {
                Text(model.scanner?.shortModel ?? "ScanSnap")
                    .font(.title2.bold())
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassCapsule()
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(model.scanner?.model ?? "ScanSnap"), \(model.statusSummary.text)")
    }

    private var unavailableBadge: some View {
        Image(systemName: "exclamationmark")
            .font(.headline.weight(.heavy))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(.orange, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            .offset(x: -8, y: -8)
            .accessibilityHidden(true)
    }

    private var scanSettings: some View {
        VStack(spacing: 0) {
            settingRow("Color") {
                Picker("Color", selection: $colorMode) {
                    Text("Color").tag(ColorMode.color)
                    Text("Gray").tag(ColorMode.gray)
                }
            }
            Divider().padding(.leading, 16)
            settingRow("Resolution") {
                Picker("Resolution", selection: $resolution) {
                    Text("150").tag(Resolution.standard)
                    Text("300").tag(Resolution.high)
                    Text("600").tag(Resolution.maximum)
                }
            }
        }
        .card()
        .disabled(model.isScanning)
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder picker: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            picker()
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var thingsToTry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Things to try")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
            VStack(alignment: .leading, spacing: 0) {
                HelpRow(symbol: "power", color: .iconGreen, text: "Turn the scanner on")
                    .padding(.horizontal, 16).padding(.vertical, 10)
                Divider().padding(.leading, 58)
                HelpRow(symbol: "desktopcomputer", color: .iconIndigo, text: "Quit ScanSnap Home on other devices")
                    .padding(.horizontal, 16).padding(.vertical, 10)
                Divider().padding(.leading, 58)
                HelpRow(symbol: "cable.connector", color: .iconGray, text: "Unplug its USB cable")
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    #if os(macOS)
    @ViewBuilder
    private var macAction: some View {
        if isUnavailable {
            Button {
                model.retry()
            } label: {
                Text("Try Again").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else {
            Button {
                model.scan()
            } label: {
                Text("Scan").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canScan)
        }
    }
    #endif
}

/// After pairing: the person picks this device on the scanner's touch screen.
struct ChooseOnScannerView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingForget = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 16)
            TouchPanelIllustration(highlightedName: model.identity.name)
            VStack(spacing: 8) {
                Text("Pick “\(model.identity.name)”")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text("On the scanner, tap the name at the top of the screen.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Waiting")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            Button("Use a Different Scanner") { isConfirmingForget = true }
                .buttonStyle(.borderless)
        }
        .padding(32)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("Use a different scanner?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget \(model.scanner?.shortModel ?? "Scanner")", role: .destructive) { model.forgetScanner() }
        }
    }
}

/// The scanner's "Selecting a User" screen, drawn in its own colors, with this device picked.
private struct TouchPanelIllustration: View {
    let highlightedName: String

    private static let blue = Color(red: 0.18, green: 0.51, blue: 0.86)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.25), radius: 24, y: 14)
            screen
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .padding(9)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .frame(width: 340, height: 250)
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The scanner’s Selecting a User screen, with “\(highlightedName)” picked")
    }

    private var screen: some View {
        VStack(spacing: 0) {
            Text("Selecting a User")
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 25)
                .background(Color(white: 0.4))
            row(name: nil, color: Self.blue, isPicked: false)
            row(name: highlightedName, color: Color(red: 0.79, green: 0.19, blue: 0.55), isPicked: true)
            row(name: "All users", color: Color(white: 0.55), isPicked: false, isGroup: true)
            Spacer(minLength: 0)
        }
        .frame(width: 300, height: 170)
        .background(Color(white: 0.85))
    }

    /// One user. `name` nil stands for someone else's computer.
    private func row(name: String?, color: Color, isPicked: Bool, isGroup: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: isGroup ? "person.2.fill" : "person.fill")
                .font(.system(size: 10))
                .foregroundStyle(isPicked ? color : Color.white)
                .frame(width: 19, height: 19)
                .background(isPicked ? Color.white : color, in: RoundedRectangle(cornerRadius: 3))
            if let name {
                Text(name)
                    .font(.system(size: 12, weight: isPicked ? .semibold : .regular))
                    .lineLimit(1)
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(white: 0.82))
                    .frame(width: 90, height: 8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isPicked ? Color.white : Color(white: 0.2))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(isPicked ? Self.blue : Color.white)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(white: 0.78)).frame(height: 0.5)
        }
        .overlay(alignment: .trailing) {
            if isPicked {
                Circle()
                    .fill(.white.opacity(0.4))
                    .frame(width: 28, height: 28)
                    .padding(.trailing, 70)
            }
        }
    }
}
