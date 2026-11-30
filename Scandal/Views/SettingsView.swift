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
    @AppStorage(Preferences.recognizeTextKey) private var recognizeText = true
    @AppStorage(Preferences.scannerColorKey) private var scannerColor = ScannerColor.black
    @State private var isConfirmingForget = false
    @State private var isShowingDiagnostics = false

    var body: some View {
        Form {
            Section {
                Picker("Color", selection: $colorMode) {
                    Text("Color").tag(ColorMode.color)
                    Text("Grayscale").tag(ColorMode.gray)
                }
                Picker("Quality", selection: $resolution) {
                    Text("Standard").tag(Resolution.standard)
                    Text("High").tag(Resolution.high)
                    Text("Maximum").tag(Resolution.maximum)
                }
            } footer: {
                Text("Standard is 150 dpi, High is 300 dpi, and Maximum is 600 dpi. Higher quality makes larger files.")
            }

            Section {
                Toggle("Skip Blank Pages", isOn: $skipBlankPages)
                Toggle("Make Text Searchable", isOn: $recognizeText)
            } footer: {
                Text("Text is recognized on this device, so you can search and copy it in the PDF.")
            }

            if let scanner = model.scanner {
                Section("Scanner") {
                    Image(scanner.imageName(color: scannerColor))
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 160)
                        .accessibilityHidden(true)
                    Picker("Scanner Color", selection: $scannerColor) {
                        ForEach(ScannerColor.allCases) { color in
                            Text(color.title).tag(color)
                        }
                    }
                    LabeledContent("Model", value: scanner.model.isEmpty ? "ScanSnap" : scanner.model)
                    if !scanner.name.isEmpty {
                        LabeledContent("Name", value: scanner.name)
                    }
                    LabeledContent("IP Address", value: scanner.ip)
                    LabeledContent("Shown on Scanner As", value: model.identity.name)
                    Button("Scanner Diagnostics…") { isShowingDiagnostics = true }
                    Button("Forget Scanner…", role: .destructive) { isConfirmingForget = true }
                }
            }
        }
        .sheet(isPresented: $isShowingDiagnostics) {
            ScannerDiagnosticsView()
                .environment(model)
        }
        .confirmationDialog("Forget this scanner?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget Scanner", role: .destructive) { model.forgetScanner() }
        } message: {
            Text("You can set it up again at any time.")
        }
    }
}
