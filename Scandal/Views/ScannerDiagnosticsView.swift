import SwiftUI

/// Everything the scanner says about itself, as text to copy or share. Used to find details that
/// Scandal doesn't decode yet, such as the scanner's color.
struct ScannerDiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var report: String?

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    ScrollView([.vertical, .horizontal]) {
                        Text(report)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                    }
                } else {
                    ProgressView("Reading from the scanner…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Scanner Diagnostics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if let report {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Copy", systemImage: "doc.on.doc") { copy(report) }
                        ShareLink(item: report)
                        Button("Read Again", systemImage: "arrow.clockwise") {
                            self.report = nil
                            Task { await load() }
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 620, idealWidth: 720, minHeight: 520, idealHeight: 640)
        #endif
        .task { await load() }
    }

    private func load() async {
        report = await model.scannerDiagnostics()
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
