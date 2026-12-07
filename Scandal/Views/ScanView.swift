import SwiftUI

/// The main screen: the scanner while there's nothing scanned yet, the pages otherwise.
/// The document gets its name when it's saved, in the system's save panel.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingDiscard = false
    @State private var isShowingSettings = false
    @State private var previewPage: ScannedPage?
    #if DEBUG && os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    private var document: ScanDocument { model.document }
    private var hasPages: Bool { !document.isEmpty || model.isScanning }
    private var canSave: Bool { !model.isScanning && !document.includedPages.isEmpty }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Group {
                if hasPages {
                    PageGrid(previewPage: $previewPage)
                } else {
                    StatusView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar { toolbar }
            #if os(macOS)
            .navigationTitle(windowTitle)
            .navigationSubtitle(windowSubtitle)
            #else
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .bottomBar(overScrollingContent: hasPages) { bottomBar }
            .sheet(isPresented: $isShowingSettings) {
                NavigationStack {
                    SettingsForm()
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                DoneButton { isShowingSettings = false }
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
        .sheet(item: $previewPage) { page in
            PagePreview(page: page)
        }
        #if DEBUG
        .onAppear {
            #if os(macOS)
            ReviewDemo.sizeWindow()
            if ReviewDemo.current == .settings {
                // After the main window is sized and in front.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    openSettings()
                    ReviewDemo.placeSettingsWindow()
                }
            }
            #endif
            if ReviewDemo.current == .settings { isShowingSettings = true }
            if ReviewDemo.current == .preview { previewPage = document.includedPages.first }
        }
        .task(id: model.connection == .ready) {
            // The autoplaying setup demo ends on Settings, where the device's name shows.
            guard ReviewDemo.current == .setup, ReviewDemo.autoplay, model.connection == .ready else { return }
            try? await Task.sleep(for: .seconds(2.5))
            isShowingSettings = true
        }
        #endif
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    }

    private var pageCount: String {
        let count = document.includedPages.count
        return count == 1 ? "1 Page" : "\(count) Pages"
    }

    #if os(macOS)
    private var windowTitle: String {
        if !hasPages { return "Scandal" }
        return model.isScanning && document.includedPages.isEmpty ? "Scanning…" : pageCount
    }

    private var windowSubtitle: String {
        hasPages ? "\(model.scanner?.shortModel ?? "Scanner") · \(model.statusSummary.text)" : ""
    }
    #endif

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(macOS)
        if hasPages {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.isScanning {
                    Button(model.isStopping ? "Finishing…" : "Done", systemImage: "checkmark") { model.stopScanning() }
                        .disabled(model.isStopping)
                        .help("Stop after the current sheet. The pages scanned so far are kept.")
                } else {
                    Button("Scan More", systemImage: "plus") { model.scan() }
                        .disabled(!model.canScan)
                        .help("Scan the pages in the feeder and add them")
                }
                ShareLink(item: model.shareablePDF, preview: SharePreview(document.title, icon: Image(systemName: "doc.richtext")))
                    .disabled(!canSave)
                    .help("Share as PDF")
                discardButton
                    .help("Discard the scanned pages")
                Button("Save PDF…") { model.save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || model.isPreparingPDF)
                    .help("Save as PDF")
            }
        }
        #else
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
        }
        if hasPages {
            ToolbarItem(placement: .principal) {
                ScannerStatusLabel()
            }
        }
        if !document.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: model.shareablePDF, preview: SharePreview(document.title, icon: Image(systemName: "doc.richtext")))
                    .disabled(!canSave)
                discardButton
            }
        }
        #endif
    }

    /// The dialog is attached to the button itself so that on iOS 26 it grows out of it instead
    /// of appearing in the middle of the screen.
    private var discardButton: some View {
        Button("Discard", systemImage: "trash") { isConfirmingDiscard = true }
            .disabled(model.isScanning)
            .confirmationDialog("Discard the scanned pages?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button("Discard \(document.includedPages.count == 1 ? "Page" : "\(document.includedPages.count) Pages")", role: .destructive) {
                    model.discard()
                }
            }
    }

    // MARK: iOS bottom bar

    #if os(iOS)
    @ViewBuilder
    private var bottomBar: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                Button {
                    model.stopScanning()
                } label: {
                    Label(model.isStopping ? "Finishing…" : "Done", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isStopping)
            } else if !document.isEmpty {
                Button {
                    model.scan()
                } label: {
                    Label("Scan More", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canScan)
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
                .disabled(!canSave || model.isPreparingPDF)
            } else {
                emptyDocumentAction
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var emptyDocumentAction: some View {
        switch model.connection {
        case .unavailable:
            Button {
                model.retry()
            } label: {
                Text("Try Again").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        case .waitingForSelection:
            EmptyView()
        case .connecting, .ready:
            Button {
                model.scan()
            } label: {
                Text("Scan").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canScan)
        }
    }
    #endif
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
                .glassCapsule()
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
