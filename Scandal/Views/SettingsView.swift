import SwiftUI

/// The resolution, as a pop-up menu.
struct ResolutionPicker: View {
    @Binding var selection: Resolution

    var body: some View {
        Picker("Resolution", selection: $selection) {
            ForEach(Resolution.allCases) { resolution in
                Text("\(resolution.rawValue)\u{00A0}dpi").tag(resolution)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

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
                // A plain stack rather than LabeledContent, which lines the label up with the
                // control's text baseline; the swatches have none. A custom row gets more padding
                // than the built-in ones, so some is taken back to keep the standard height, and
                // the separator starts at the text like in the other rows.
                HStack {
                    Text("Color")
                    Spacer()
                    ColorModePicker(selection: $colorMode, isCompact: true)
                }
                .padding(.vertical, -4.5)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Picker("Resolution", selection: $resolution) {
                    ForEach(Resolution.allCases) { resolution in
                        Text("\(resolution.rawValue)\u{00A0}dpi").tag(resolution)
                    }
                }
                .pickerStyle(.menu)
                Toggle("Skip Blank Pages", isOn: $skipBlankPages)
            } header: {
                Text("Scanning")
            } footer: {
                Text("Higher resolution makes larger files. Scandal recognizes text on this \(model.deviceKind), so you can always search the PDF.")
            }

            if let scanner = model.scanner {
                Section("On the Scanner") {
                    ShownAsRow()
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

/// The name the scanner shows for this device. On iOS, a row that opens its editor, like the
/// name in the system's About settings; on the Mac, a text field.
private struct ShownAsRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if os(iOS)
        NavigationLink {
            DeviceNameEditor()
        } label: {
            LabeledContent("Shown As") {
                HStack(spacing: 8) {
                    if model.isRenaming {
                        ProgressView()
                            .accessibilityLabel("Updating the scanner")
                    }
                    Text(model.identity.name)
                }
            }
        }
        #else
        DeviceNameField()
        #endif
    }
}

#if os(iOS)
private struct DeviceNameEditor: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text(AppModel.deviceDisplayName))
                    .focused($isEditing)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .onSubmit { isEditing = false }
                    .onChange(of: name) { _, new in
                        if new.count > 30 { name = String(new.prefix(30)) }
                    }
                    .accessibilityLabel("Name")
            } footer: {
                Text("Your scanner shows this name to identify this \(model.deviceKind).")
            }
        }
        .navigationTitle("Shown As")
        .onAppear {
            name = model.identity.name
            isEditing = true
        }
        .onDisappear { model.rename(to: name) }
    }
}
#else
private struct DeviceNameField: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        LabeledContent("Shown As") {
            HStack(spacing: 8) {
                if model.isRenaming {
                    ProgressView().controlSize(.small)
                }
                TextField("Shown As", text: $name, prompt: Text(AppModel.deviceDisplayName))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isEditing)
                    .onSubmit { model.rename(to: name) }
                    .onChange(of: isEditing) { _, editing in
                        if !editing { model.rename(to: name) }
                    }
                    .onChange(of: name) { _, new in
                        if new.count > 30 { name = String(new.prefix(30)) }
                    }
            }
        }
        .onAppear { name = model.identity.name }
        .onChange(of: model.identity.name) { _, new in
            if !isEditing { name = new }
        }
    }
}
#endif
