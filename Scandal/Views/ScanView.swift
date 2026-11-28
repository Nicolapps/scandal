import SwiftUI

/// The main screen: the scanner's status when there's nothing scanned yet, the pages otherwise.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingDiscard = false
    @State private var isShowingSettings = false
    @State private var previewPage: ScannedPage?

    private var document: ScanDocument { model.document }
    private var hasPages: Bool { !document.isEmpty || model.isScanning }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Group {
                if hasPages {
                    PageGrid(previewPage: $previewPage)
                        .background(Color.pageBackdrop)
                } else {
                    StatusView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(DocumentTitle(document: document, hasPages: hasPages))
            .toolbar { toolbar }
            #if os(macOS)
            .navigationSubtitle(statusText)
            #else
            .safeAreaInset(edge: .bottom) { bottomBar }
            .sheet(isPresented: $isShowingSettings) {
                NavigationStack {
                    SettingsForm()
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { isShowingSettings = false }
                            }
                        }
                }
            }
            #endif
        }
        .overlay(alignment: .bottom) { SavedBanner() }
        .fileExporter(isPresented: $model.isExporting, document: model.exportFile, contentType: .pdf,
                      defaultFilename: document.title) { model.exportFinished($0) }
        .alert(model.alert?.title ?? "", isPresented: alertBinding, presenting: model.alert) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
        .confirmationDialog("Discard the scanned pages?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
            Button("Discard \(document.includedPages.count == 1 ? "Page" : "\(document.includedPages.count) Pages")", role: .destructive) {
                model.discard()
            }
        }
        .sheet(item: $previewPage) { page in
            PagePreview(page: page)
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    }

    private var statusText: String {
        let name = model.scanner?.shortModel ?? "Scanner"
        if model.isScanning { return "\(name) — Scanning…" }
        switch model.connection {
        case .connecting: return "\(name) — Connecting…"
        case .waitingForSelection: return "\(name) — Waiting for you to choose this Mac"
        case .unavailable: return "\(name) — Not Connected"
        case .ready: return model.feederEmpty == true ? "\(name) — No Paper" : "\(name) — Ready"
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(macOS)
        ToolbarItemGroup(placement: .primaryAction) {
            if !document.isEmpty {
                Button("Discard", systemImage: "trash") { isConfirmingDiscard = true }
                    .disabled(model.isScanning)
                    .help("Discard the scanned pages")
                ShareLink(item: model.shareablePDF, preview: SharePreview(document.title, icon: Image(systemName: "doc.richtext")))
                    .disabled(model.isScanning || document.includedPages.isEmpty)
                    .help("Share as PDF")
                Button("Save", systemImage: "square.and.arrow.down") { model.save() }
                    .disabled(model.isScanning || document.includedPages.isEmpty || model.isPreparingPDF)
                    .help("Save as PDF (⌘S)")
            }
            scanOrStopButton
        }
        #else
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
        }
        if !document.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: model.shareablePDF, preview: SharePreview(document.title, icon: Image(systemName: "doc.richtext")))
                    .disabled(model.isScanning || document.includedPages.isEmpty)
                Button("Discard", systemImage: "trash") { isConfirmingDiscard = true }
                    .disabled(model.isScanning)
            }
        }
        #endif
    }

    @ViewBuilder
    private var scanOrStopButton: some View {
        if model.isScanning {
            Button(model.isStopping ? "Stopping…" : "Stop", systemImage: "stop.fill") { model.stopScanning() }
                .disabled(model.isStopping)
                .help("Stop after the current sheet")
        } else {
            Button("Scan", systemImage: "scanner") { model.scan() }
                .disabled(!model.canScan)
                .help("Scan the pages in the feeder (⌘↩)")
        }
    }

    // MARK: iOS bottom bar

    #if os(iOS)
    private var bottomBar: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                Button {
                    model.stopScanning()
                } label: {
                    Label(model.isStopping ? "Stopping…" : "Stop", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isStopping)
            } else if document.isEmpty {
                scanButton(title: scanButtonTitle)
                    .buttonStyle(.borderedProminent)
            } else {
                scanButton(title: "Scan More")
                    .buttonStyle(.bordered)
                Button {
                    model.save()
                } label: {
                    Group {
                        if model.isPreparingPDF {
                            ProgressView()
                        } else {
                            Label("Save PDF", systemImage: "square.and.arrow.down")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(document.includedPages.isEmpty || model.isPreparingPDF)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .padding(.top, 8)
    }

    private func scanButton(title: String) -> some View {
        Button {
            model.scan()
        } label: {
            Label(title, systemImage: "scanner")
                .frame(maxWidth: .infinity)
        }
        .disabled(!model.canScan)
    }

    private var scanButtonTitle: String {
        switch model.connection {
        case .ready: "Scan"
        case .connecting: "Connecting…"
        case .waitingForSelection, .unavailable: "Scan"
        }
    }
    #endif
}

/// iOS: a renamable inline title once there are pages (the name becomes the file name).
/// macOS: the window title.
private struct DocumentTitle: ViewModifier {
    @Bindable var document: ScanDocument
    var hasPages: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        if hasPages {
            content
                .navigationTitle($document.title)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            content
                .navigationTitle("Scandal")
                .navigationBarTitleDisplayMode(.inline)
        }
        #else
        content.navigationTitle(hasPages ? document.title : "Scandal")
        #endif
    }
}

/// A brief confirmation after saving.
private struct SavedBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let saved = model.savedConfirmation {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Saved “\(saved.fileName)”")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    #if os(macOS)
                    if let url = saved.url {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                            model.dismissSavedConfirmation()
                        }
                        .buttonStyle(.link)
                    }
                    #endif
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                #if os(macOS)
                .padding(.bottom, 24)
                #else
                .padding(.bottom, 96)
                #endif
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { model.dismissSavedConfirmation() }
            }
        }
        .animation(.spring(duration: 0.35), value: model.savedConfirmation)
    }
}
