import SwiftUI

/// What you see when nothing has been scanned yet: the scanner, its state, and the scan settings.
struct StatusView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.colorModeKey) private var colorMode = ColorMode.color
    @AppStorage(Preferences.resolutionKey) private var resolution = Resolution.high
    @State private var nearbyScanners: [ScannerInfo] = []
    @StateObject private var wifi = WiFiNetwork()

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
        .task { await searchForOtherScanners() }
    }

    // MARK: Pieces

    /// The scanner's name. A menu listing the other scanners on the network, to switch to one.
    private var nameMenu: some View {
        Menu {
            let others = otherScanners
            if !others.isEmpty {
                Section("Other Scanners") {
                    ForEach(others) { scanner in
                        Button {
                            switchTo(scanner)
                        } label: {
                            Text(scanner.shortModel)
                            Text(scanner.name.isEmpty ? scanner.ip : scanner.name)
                        }
                    }
                }
            }
            Button("Find Other Scanners…", systemImage: "magnifyingglass") {
                model.forgetScanner()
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

    private var otherScanners: [ScannerInfo] {
        nearbyScanners.filter { $0.id != model.scanner?.id }
    }

    /// Adds this device to the other scanner; the setup screen shows the progress.
    private func switchTo(_ scanner: ScannerInfo) {
        model.forgetScanner()
        Task { await model.setUp(scanner) }
    }

    /// Looks for other scanners while this screen is shown, not too often: the one in use is
    /// connected and doesn't need it.
    private func searchForOtherScanners() async {
        while !Task.isCancelled {
            let found = await model.searchForScanners()
            if !Task.isCancelled, !found.isEmpty { nearbyScanners = found }
            try? await Task.sleep(for: .seconds(20))
        }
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
                ColorModePicker(selection: $colorMode)
            }
            Divider().padding(.leading, 16)
            settingRow("Resolution") {
                ResolutionPicker(selection: $resolution)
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
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var thingsToTry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Things to Try")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
            VStack(alignment: .leading, spacing: 0) {
                HelpRow(symbol: "power", color: .iconGreen, text: "Turn the scanner on")
                    .padding(.horizontal, 16).padding(.vertical, 10)
                Divider().padding(.leading, 58)
                WiFiHelpRow(deviceKind: model.deviceKind, wifi: wifi)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                Divider().padding(.leading, 58)
                HelpRow(symbol: "desktopcomputer", color: .iconIndigo, text: "Quit ScanSnap Home on your other devices")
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

/// After pairing: the person selects this device on the scanner's touchscreen.
struct ChooseOnScannerView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingForget = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 16)
            TouchPanelIllustration(deviceName: model.identity.name)
            VStack(spacing: 8) {
                Text("Select “\(model.identity.name)”")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text("On the scanner’s screen, tap the round icon at the top left, then select this \(model.deviceKind) in the list.")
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
