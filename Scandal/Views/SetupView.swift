import SwiftUI

/// First launch: name this device, then find the scanner on the network and add this device to
/// it. Like AirDrop, this device sits in the middle of the rings and the scanners that answer
/// appear around it. Going from the name to the search, the device's disc stays on screen and
/// moves into the middle of the rings.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var scanners: [ScannerInfo] = []
    /// When each scanner last answered a search.
    @State private var lastSeen: [String: Date] = [:]
    /// The rings grow in around the disc once the search starts.
    @State private var ringsShown = false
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
            let naming = model.needsName
            // While naming, the disc sits above the form; then it moves into the middle of the rings.
            let discY = proxy.size.height * (naming ? 0.22 : Self.center.y)
            ZStack {
                WaveBackdrop()

                // Behind everything else, around where the disc ends up.
                Color.clear
                    .frame(width: 104, height: 104)
                    .background {
                        WaveRings(isPulsing: scanners.isEmpty || isPairing)
                            .scaleEffect(ringsShown ? 1 : 0.6)
                            .opacity(ringsShown ? 1 : 0)
                    }
                    .position(x: proxy.size.width / 2, y: proxy.size.height * Self.center.y)

                if naming {
                    NameStep(deviceKind: model.deviceKind, top: discY + 44 + 28)
                        .transition(.opacity.combined(with: .offset(y: 16)))
                } else {
                    search(in: proxy.size)
                        .transition(.opacity)
                }

                // Drawn once for both steps, so it moves rather than fading between two copies.
                // Scaled as a whole, so the symbol and its circle animate together (a font size
                // doesn't animate, so resizing them separately made the symbol jump).
                deviceDisc
                    .scaleEffect(naming ? 88.0 / 104.0 : 1)
                    .overlay(alignment: .bottom) {
                        if !naming {
                            namePill
                                .offset(y: 38)
                                // Gone before the disc moves up rather than crossing the title, and
                                // back once the disc has settled.
                                .transition(.asymmetric(
                                    insertion: .opacity.animation(.easeIn(duration: 0.3).delay(0.4)),
                                    removal: .opacity.animation(.easeOut(duration: 0.1))
                                ))
                        }
                    }
                    .position(x: proxy.size.width / 2, y: discY)

                // Tapping the disc or its name goes back to the name step.
                if !naming {
                    Button {
                        withAnimation(.spring(duration: 0.8, bounce: 0.12)) { model.editName() }
                    } label: {
                        Color.clear
                            .frame(width: 190, height: 190)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isPairing)
                    .position(x: proxy.size.width / 2, y: discY + 30)
                    .accessibilityLabel("This \(model.deviceKind), \(model.identity.name)")
                    .accessibilityHint("Changes the name your scanner shows.")
                }
            }
        }
        .animation(.spring(duration: 0.5), value: scanners.map(\.id))
        #if DEBUG && os(macOS)
        .onAppear { ReviewDemo.sizeWindow() }
        #endif
        .onChange(of: model.needsName, initial: true) { _, naming in
            if naming {
                withAnimation(.easeOut(duration: 0.3)) { ringsShown = false }
            } else {
                withAnimation(.spring(duration: 0.9, bounce: 0.1).delay(0.3)) { ringsShown = true }
            }
        }
        .task(id: isPairing || model.needsName) {
            // Keep looking while this screen is shown: the scanner may still be waking up, and on
            // iOS the first search can happen before local network access is granted.
            guard !isPairing, !model.needsName else { return }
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
            Text("You can find the address in the scanner’s Wi-Fi settings, on its touchscreen.")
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

    /// The scanners found around the disc, and what to do below.
    private func search(in size: CGSize) -> some View {
        ZStack {
            ForEach(Array(scanners.prefix(Self.slots.count).enumerated()), id: \.element.id) { index, scanner in
                ScannerDisc(scanner: scanner) {
                    Task { await model.setUp(scanner) }
                }
                .disabled(isPairing)
                .position(x: size.width * Self.slots[index].x, y: size.height * Self.slots[index].y)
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
                    Button("Can’t Find Your Scanner?", systemImage: "questionmark.circle") { isShowingHelp = true }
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

    private var title: String {
        if case .pairing(let scanner) = model.setupState {
            return "Adding This \(model.deviceKind) to \(scanner.shortModel)…"
        }
        return scanners.isEmpty ? "Looking for Your Scanner" : "Select Your Scanner"
    }

    private var subtitle: String? {
        if case .failed(let message) = model.setupState { return message }
        guard scanners.isEmpty, !isPairing else { return nil }
        if let network = wifi.name {
            return "Turn on your ScanSnap and make sure it’s on the same Wi-Fi network as this \(model.deviceKind) (“\(network)”)."
        }
        return "Turn on your ScanSnap and make sure it’s on the same Wi-Fi network as this \(model.deviceKind)."
    }

    private var namePill: some View {
        HStack(spacing: 5) {
            Text(model.identity.name)
                .lineLimit(1)
            Image(systemName: "pencil")
                .foregroundStyle(.secondary)
                .imageScale(.small)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.background, in: Capsule())
        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var deviceDisc: some View {
        Image(systemName: model.deviceSymbol)
            .font(.system(size: 40, weight: .light))
            .foregroundStyle(.primary)
            .frame(width: 104, height: 104)
            .background(.background, in: Circle())
            .shadow(color: .black.opacity(0.08), radius: 14, y: 8)
            .accessibilityHidden(true)
    }
}

/// The first screen: the name the scanner shows for this device. `SetupView` draws the disc
/// above it; `top` is where the form starts, under the disc.
private struct NameStep: View {
    let deviceKind: String
    let top: CGFloat
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("Name This \(deviceKind)")
                .font(.title.bold())
                .multilineTextAlignment(.center)
            Text("Your scanner shows this name to identify this \(deviceKind).")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            TextField("Name", text: $name, prompt: Text(AppModel.deviceDisplayName))
                .focused($isEditing)
                .submitLabel(.continue)
                .onSubmit(next)
                .autocorrectionDisabled()
                .onChange(of: name) { _, new in
                    if new.count > 30 { name = String(new.prefix(30)) }
                }
                #if os(iOS)
                .font(.body)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                #else
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                #endif
                .accessibilityLabel("Name")
                .padding(.top, 28)
            Spacer(minLength: 24)
            Button(action: next) {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    #if os(iOS)
                    .frame(height: 34)
                    #endif
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            #if os(iOS)
            .buttonBorderShape(.capsule)
            #endif
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, top)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { name = model.identity.name }
    }

    private func next() {
        isEditing = false
        withAnimation(.spring(duration: 0.8, bounce: 0.12)) {
            model.chooseName(name)
        }
    }
}

/// A scanner that answered, on its white disc. Selecting it adds this device to it.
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
        .accessibilityHint("Adds this \(AppModel.deviceKind) to the scanner.")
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
                    Text("Put it on the same Wi-Fi network as this \(deviceKind) (“\(network)”)")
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
