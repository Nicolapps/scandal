import ImageIO
import SwiftUI

/// A larger look at one page.
struct PagePreview: View {
    let page: ScannedPage
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.pageBackdrop.ignoresSafeArea()
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .padding(20)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(page.isSkipped ? "Skipped Page" : "Page \(pageNumber)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Rotate Left", systemImage: "rotate.left") { page.quarterTurns -= 1 }
                    Button("Rotate Right", systemImage: "rotate.right") { page.quarterTurns += 1 }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        model.document.remove(page)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 640, idealHeight: 820)
        #endif
        .task(id: page.quarterTurns) {
            let jpeg = page.image.jpeg
            let turns = page.quarterTurns
            let rendered = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                      let large = PageProcessor.thumbnail(source, maxPixelSize: 2200)
                else { return nil }
                return large.rotated(quarterTurns: turns)
            }.value
            image = rendered
        }
    }

    private var pageNumber: Int {
        (model.document.includedPages.firstIndex { $0.id == page.id } ?? 0) + 1
    }
}
