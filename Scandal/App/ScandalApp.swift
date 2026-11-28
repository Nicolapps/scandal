import SwiftUI

@main
struct ScandalApp: App {
    @State private var model = AppModel()
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Scandal", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 540, minHeight: 460)
        }
        .defaultSize(width: 760, height: 620)
        .commands { ScanCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }
        #else
        WindowGroup {
            RootView()
                .environment(model)
        }
        #endif
    }
}

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.current?.releaseScannerBeforeQuitting()
        }
    }
}

struct ScanCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Scan") { model.scan() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canScan)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save as PDF…") { model.save() }
                .keyboardShortcut("s")
                .disabled(model.document.includedPages.isEmpty || model.isScanning)
        }
    }
}
#endif
