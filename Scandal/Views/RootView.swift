import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            #if DEBUG
            if ReviewDemo.current == .statusLabels {
                StatusLabelGallery()
            } else if model.scanner == nil {
                SetupView()
            } else {
                ScanView()
            }
            #else
            if model.scanner == nil {
                SetupView()
            } else {
                ScanView()
            }
            #endif
        }
        .animation(.default, value: model.scanner == nil)
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: model.suspend()
            case .active: model.resume()
            default: break
            }
        }
        #endif
    }
}

extension Color {
    /// The neutral backdrop behind page thumbnails, like in Preview or Files.
    static var pageBackdrop: Color {
        #if os(macOS)
        return Color(nsColor: .underPageBackgroundColor)
        #else
        return Color(uiColor: .secondarySystemBackground)
        #endif
    }
}
