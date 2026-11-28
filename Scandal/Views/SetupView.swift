import SwiftUI

/// First launch: find the scanner on the network and add this device to it.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var scanners: [ScannerInfo] = []
    @State private var hasSearched = false
    @State private var isEnteringAddress = false
    @State private var address = ""

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 24)

            Image(systemName: "scanner")
                .font(.system(size: 64, weight: .thin))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)

            VStack(spacing: 8) {
                Text("Connect Your ScanSnap")
                    .font(.title.bold())
                Text("Turn on your scanner and make sure it’s on the same Wi-Fi network as this \(model.deviceKind).")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Group {
                if case .pairing(let scanner) = model.setupState {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Adding this \(model.deviceKind) to \(scanner.shortModel)…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    scannerList
                }
            }
            .frame(minHeight: 120, alignment: .top)

            Spacer(minLength: 24)

            Button("Enter IP Address…") {
                isEnteringAddress = true
            }
            .buttonStyle(.borderless)
            .disabled(isPairing)
        }
        .padding(32)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isPairing) {
            // Keep looking while this screen is shown: the scanner may still be waking up, and on
            // iOS the first search can happen before local network access is granted.
            guard !isPairing else { return }
            while !Task.isCancelled {
                let found = await model.searchForScanners()
                if !Task.isCancelled {
                    withAnimation {
                        scanners = found
                        hasSearched = true
                    }
                }
                try? await Task.sleep(for: .seconds(3))
            }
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
            Text("If your scanner isn’t found automatically, enter the address shown in its Wi-Fi settings.")
        }
    }

    private var isPairing: Bool {
        if case .pairing = model.setupState { true } else { false }
    }

    @ViewBuilder
    private var scannerList: some View {
        VStack(spacing: 12) {
            if scanners.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(hasSearched ? "Still looking…" : "Looking for scanners…")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
                if hasSearched {
                    Text("If ScanSnap Home is open on another device, quit it — the scanner hides while it’s in use.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(scanners) { scanner in
                        Button {
                            Task { await model.setUp(scanner) }
                        } label: {
                            ScannerRow(scanner: scanner)
                        }
                        .buttonStyle(.plain)
                        if scanner.id != scanners.last?.id {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if case .failed(let message) = model.setupState {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
        }
    }
}

private struct ScannerRow: View {
    let scanner: ScannerInfo

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "scanner.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(scanner.model.isEmpty ? "ScanSnap" : scanner.model)
                    .font(.headline)
                Text(scanner.name.isEmpty ? scanner.ip : "\(scanner.name) · \(scanner.ip)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("Connect")
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}
