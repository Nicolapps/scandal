import SwiftUI

/// macOS Settings window.
struct SettingsView: View {
    var body: some View {
        SettingsForm()
            .formStyle(.grouped)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsForm: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.colorModeKey) private var colorMode = ColorMode.color
    @AppStorage(Preferences.resolutionKey) private var resolution = Resolution.high
    @AppStorage(Preferences.skipBlankPagesKey) private var skipBlankPages = true
    @State private var isConfirmingForget = false
    @State private var isShowingDiagnostics = false

    var body: some View {
        Form {
            if let scanner = model.scanner {
                Section {
                    VStack(spacing: 4) {
                        ScannerPicture(model: scanner.model)
                            .frame(maxWidth: 200, maxHeight: 130)
                        Text(scanner.shortModel)
                            .font(.title3.bold())
                        HStack(spacing: 6) {
                            StatusDot(color: model.statusSummary.color)
                            Text(model.statusSummary.text)
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
            }

            Section {
                Picker("Color", selection: $colorMode) {
                    Text("Color").tag(ColorMode.color)
                    Text("Gray").tag(ColorMode.gray)
                }
                Picker("Resolution", selection: $resolution) {
                    Text("150").tag(Resolution.standard)
                    Text("300").tag(Resolution.high)
                    Text("600").tag(Resolution.maximum)
                }
                Toggle("Skip Blank Pages", isOn: $skipBlankPages)
            } header: {
                Text("Scanning")
            } footer: {
                Text("Resolution is in dots per inch; higher makes larger files. Text in the PDF is always searchable: it’s recognized on this device.")
            }
            .pickerStyle(.segmented)

            if let scanner = model.scanner {
                Section("On the Scanner") {
                    LabeledContent("Shown As", value: model.identity.name)
                    LabeledContent("Model", value: scanner.model.isEmpty ? "ScanSnap" : scanner.model)
                    if !scanner.name.isEmpty {
                        LabeledContent("Name", value: scanner.name)
                    }
                    LabeledContent("IP Address", value: scanner.ip)
                    Button("Scanner Diagnostics…") { isShowingDiagnostics = true }
                    Button("Forget This Scanner…", role: .destructive) { isConfirmingForget = true }
                }
            }
        }
        .confirmationDialog("Forget this scanner?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget Scanner", role: .destructive) { model.forgetScanner() }
        } message: {
            Text("You can set it up again at any time.")
        }
        .sheet(isPresented: $isShowingDiagnostics) {
            ScannerDiagnosticsView()
                .environment(model)
        }
    }
}
