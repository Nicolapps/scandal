import SwiftUI

/// First launch: find the scanner on the network and add this device to it. Like AirDrop, this
/// device sits in the middle of the rings and the scanners that answer appear around it.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var scanners: [ScannerInfo] = []
    /// When each scanner last answered a search.
    @State private var lastSeen: [String: Date] = [:]
    @State private var isShowingHelp = false
    @State private var isShowingDetails = false
    @State private var wantsAddressEntry = false
    @State private var isEnteringAddress = false
    @State private var address = ""
    @StateObject private var wifi = WiFiNetwork()

    private static let center = UnitPoint(x: 0.5, y: 0.36)
    /// Where found scanners sit on the rings, as fractions of the view.
    private static let slots: [UnitPoint] = [
        UnitPoint(x: 0.24, y: 0.15), UnitPoint(x: 0.76, y: 0.56),
        UnitPoint(x: 0.76, y: 0.15), UnitPoint(x: 0.24, y: 0.56),
    ]

    private var isPairing: Bool {
        if case .pairing = model.setupState { true } else { false }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                WaveBackdrop()

                deviceDisc
                    .background { WaveRings(isPulsing: scanners.isEmpty || isPairing) }
                    .position(x: proxy.size.width * Self.center.x, y: proxy.size.height * Self.center.y)

                ForEach(Array(scanners.prefix(Self.slots.count).enumerated()), id: \.element.id) { index, scanner in
                    ScannerDisc(scanner: scanner) {
                        Task { await model.setUp(scanner) }
                    }
                    .disabled(isPairing)
                    .position(x: proxy.size.width * Self.slots[index].x, y: proxy.size.height * Self.slots[index].y)
                    .transition(.scale.combined(with: .opacity))
                }

                VStack(spacing: 8) {
                    Spacer()
                    if isPairing {
                        ProgressView()
                            .padding(.bottom, 4)
                    }
                    Text(title)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    if let subtitle {
                        Text(subtitle)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if case .failed = model.setupState {
                        Button("Show Details") { isShowingDetails = true }
                            .buttonStyle(.borderless)
                            .font(.footnote)
                    }
                    if !isPairing {
                        Button("Don’t See Your Scanner?", systemImage: "questionmark.circle") { isShowingHelp = true }
                            .labelStyle(.titleAndIcon)
                            .buttonStyle(.borderless)
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 32)
                .padding(.bottom, 28)
            }
        }
        .animation(.spring(duration: 0.5), value: scanners.map(\.id))
        .task(id: isPairing) {
            // Keep looking while this screen is shown: the scanner may still be waking up, and on
            // iOS the first search can happen before local network access is granted.
            guard !isPairing else { return }
            while !Task.isCancelled {
                let found = await model.searchForScanners()
                if !Task.isCancelled {
                    update(with: found)
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .sheet(isPresented: $isShowingHelp, onDismiss: {
            if wantsAddressEntry {
                wantsAddressEntry = false
                isEnteringAddress = true
            }
        }) {
            SetupHelpView(deviceKind: model.deviceKind, wifi: wifi) {
                wantsAddressEntry = true
                isShowingHelp = false
            }
        }
        .sheet(isPresented: $isShowingDetails) {
            TranscriptView()
        }
        .alert("Enter IP Address", isPresented: $isEnteringAddress) {
            TextField("192.168.1.20", text: $address)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Connect") {
                let ip = address.trimmingCharacters(in: .whitespaces)
                guard IPv4.isValid(ip) else { return }
                Task { await model.setUp(await model.lookUpScanner(at: ip)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The address is shown in the scanner’s Wi-Fi settings, on its touch screen.")
        }
    }

    /// Keeps scanners in their places, and keeps showing one that stopped answering for a while:
    /// after a session (such as a failed attempt to add this device) it ignores searches for up to
    /// a minute and a half, and it should stay there to tap again.
    private func update(with found: [ScannerInfo]) {
        let now = Date()
        for scanner in found { lastSeen[scanner.id] = now }
        let updated: [ScannerInfo] = scanners.compactMap { shown in
            if let fresh = found.first(where: { $0.id == shown.id }) { return fresh }
            guard let seen = lastSeen[shown.id], now.timeIntervalSince(seen) < 120 else { return nil }
            return shown
        }
        let new = found.filter { scanner in !updated.contains { $0.id == scanner.id } }
        scanners = updated + new
    }

    private var title: String {
        if case .pairing(let scanner) = model.setupState {
            return "Adding This \(model.deviceKind) to \(scanner.shortModel)…"
        }
        return scanners.isEmpty ? "Looking for Your Scanner" : "Tap Your Scanner"
    }

    private var subtitle: String? {
        if case .failed(let message) = model.setupState { return message }
        guard scanners.isEmpty, !isPairing else { return nil }
        if let network = wifi.name {
            return "Turn on your ScanSnap and make sure it’s on “\(network)”, the same Wi-Fi network as this \(model.deviceKind)."
        }
        return "Turn on your ScanSnap and make sure it’s on the same Wi-Fi network as this \(model.deviceKind)."
    }

    private var deviceDisc: some View {
        Image(systemName: model.deviceSymbol)
            .font(.system(size: 40, weight: .light))
            .foregroundStyle(.primary)
            .frame(width: 104, height: 104)
            .background(.background, in: Circle())
            .shadow(color: .black.opacity(0.08), radius: 14, y: 8)
            .accessibilityLabel("This \(model.deviceKind)")
    }
}

/// A scanner that answered, on its white disc. Tapping it adds this device to it.
private struct ScannerDisc: View {
    let scanner: ScannerInfo
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ScannerPicture(model: scanner.model)
                    .padding(16)
                    .frame(width: 96, height: 96)
                    .background(.background, in: Circle())
                    .shadow(color: .black.opacity(0.1), radius: 14, y: 8)
                    .padding(.bottom, 4)
                Text(scanner.shortModel)
                    .font(.subheadline.weight(.semibold))
                Text(scanner.name.isEmpty ? scanner.ip : scanner.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 130)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(scanner.model.isEmpty ? "ScanSnap" : scanner.model), \(scanner.ip)")
        .accessibilityHint("Adds this device to the scanner.")
    }
}

/// What to check when the scanner doesn't show up, and a way to enter its address.
private struct SetupHelpView: View {
    let deviceKind: String
    @ObservedObject var wifi: WiFiNetwork
    let enterAddress: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HelpRow(symbol: "power", color: .iconGreen, text: "Turn the scanner on")
                    WiFiHelpRow(deviceKind: deviceKind, wifi: wifi)
                    HelpRow(symbol: "desktopcomputer", color: .iconIndigo, text: "Quit ScanSnap Home on your other devices")
                    HelpRow(symbol: "cable.connector", color: .iconGray, text: "Unplug its USB cable")
                }
                Section {
                    Button("Enter IP Address…", action: enterAddress)
                }
            }
            .formStyle(.grouped)
            #if os(iOS)
            .fitsSheetToContent($contentHeight)
            #endif
            .navigationTitle("Can’t Find Your Scanner?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneButton { dismiss() }
                }
            }
        }
        #if os(iOS)
        .presentationDetents(contentHeight.map { [.height($0)] } ?? [.medium, .large])
        #else
        .frame(width: 420, height: 340)
        #endif
    }
}

#if os(iOS)
private extension View {
    /// Reports the form's height, title bar included, so the sheet can be exactly that tall and
    /// keep the same margin below the last section as on its sides.
    @ViewBuilder
    func fitsSheetToContent(_ height: Binding<CGFloat?>) -> some View {
        if #available(iOS 18.0, *) {
            onScrollGeometryChange(for: CGFloat.self) { geometry in
                // The bottom inset is the home indicator's, which the sheet already makes room for.
                geometry.contentSize.height + geometry.contentInsets.top
            } action: { _, new in
                height.wrappedValue = new
            }
        } else {
            self
        }
    }
}
#endif

/// The Wi-Fi step, with the network's name once known, or a button under it to look it up.
struct WiFiHelpRow: View {
    let deviceKind: String
    @ObservedObject var wifi: WiFiNetwork

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                if let network = wifi.name {
                    Text("Put it on “\(network)”, the same Wi-Fi network as this \(deviceKind)")
                } else {
                    Text("Put it on the same Wi-Fi network as this \(deviceKind)")
                }
                if wifi.state == .canAsk {
                    Button("Which Wi-Fi Is This \(deviceKind) On?") { wifi.requestName() }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
            }
        } icon: {
            HelpIcon(symbol: "wifi", color: .iconBlue)
        }
    }
}

struct HelpRow: View {
    let symbol: String
    let color: Color
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            HelpIcon(symbol: symbol, color: color)
        }
    }
}

private struct HelpIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
