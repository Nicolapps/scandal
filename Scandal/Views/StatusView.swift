import SwiftUI

/// What you see when nothing has been scanned yet: the scanner's state and what to do next.
struct StatusView: View {
    @Environment(AppModel.self) private var model

    private var name: String { model.scanner?.shortModel ?? "ScanSnap" }

    var body: some View {
        switch model.connection {
        case .connecting:
            ContentUnavailableView {
                Label("Connecting to \(name)…", systemImage: "scanner")
            } description: {
                Text("Make sure the scanner is turned on.")
            } actions: {
                ProgressView()
                    .controlSize(.small)
            }

        case .waitingForSelection:
            ContentUnavailableView {
                Label("Choose This \(model.deviceKind) on the Scanner", systemImage: "hand.tap")
            } description: {
                Text("On the \(name)’s touch screen, switch the user to “\(model.identity.name)”. Scandal connects as soon as you do.")
            } actions: {
                ProgressView()
                    .controlSize(.small)
            }

        case .unavailable(let message):
            ContentUnavailableView {
                Label("\(name) Not Available", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { model.retry() }
            }

        case .ready:
            ContentUnavailableView {
                Label(model.feederEmpty == true ? "Load Your Document" : "Ready to Scan", systemImage: "scanner")
            } description: {
                Text(model.feederEmpty == true
                     ? "Put the pages in the \(name)’s feeder, then press Scan here or on the scanner."
                     : "Press Scan here or on the scanner.")
            } actions: {
                #if os(macOS)
                Button {
                    model.scan()
                } label: {
                    Text("Scan")
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canScan)
                #endif
            }
        }
    }
}
