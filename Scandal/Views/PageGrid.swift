import SwiftUI

/// The scanned pages. Drag to reorder; right-click or long-press for more.
struct PageGrid: View {
    @Environment(AppModel.self) private var model
    @Binding var previewPage: ScannedPage?

    private var document: ScanDocument { model.document }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 24)], spacing: 28) {
                ForEach(document.visiblePages) { page in
                    PageCell(page: page, label: label(for: page))
                        #if os(macOS)
                        .onTapGesture(count: 2) { previewPage = page }
                        #else
                        .onTapGesture { previewPage = page }
                        #endif
                        .contextMenu { menu(for: page) }
                        .draggable(page.id.uuidString) {
                            Image(decorative: page.thumbnail, scale: 1)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 120)
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                            withAnimation { document.move(id, before: page.id) }
                            return true
                        }
                }
                if model.isScanning {
                    ScanningCell()
                }
            }
            .padding(24)
            .animation(.default, value: document.visiblePages.map(\.id))

            if document.skippedCount > 0 {
                Button {
                    withAnimation { document.showsSkippedPages.toggle() }
                } label: {
                    Text(skippedText)
                        .font(.footnote)
                }
                .buttonStyle(.borderless)
                .padding(.bottom, 24)
            }
        }
    }

    private var skippedText: String {
        let count = document.skippedCount
        if document.showsSkippedPages {
            return "Hide Blank Pages"
        }
        return count == 1 ? "1 blank page skipped · Show" : "\(count) blank pages skipped · Show"
    }

    private func label(for page: ScannedPage) -> String {
        guard !page.isSkipped else { return "Skipped" }
        let number = (document.includedPages.firstIndex { $0.id == page.id } ?? 0) + 1
        return "\(number)"
    }

    @ViewBuilder
    private func menu(for page: ScannedPage) -> some View {
        Button("Rotate Left", systemImage: "rotate.left") { page.quarterTurns -= 1 }
        Button("Rotate Right", systemImage: "rotate.right") { page.quarterTurns += 1 }
        if page.isSkipped {
            Button("Include Page", systemImage: "plus.circle") {
                withAnimation { page.isSkipped = false }
                if Preferences.recognizesText { page.startTextRecognition() }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            withAnimation { document.remove(page) }
        }
    }
}

private let thumbnailHeight: CGFloat = 200

private struct PageCell: View {
    let page: ScannedPage
    let label: String

    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: page.thumbnail, scale: 1)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                .frame(maxWidth: .infinity, minHeight: thumbnailHeight, maxHeight: thumbnailHeight)
            Text(label)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .opacity(page.isSkipped ? 0.4 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.isSkipped ? "Skipped blank page" : "Page \(label)")
        .accessibilityAddTraits(.isButton)
    }
}

private struct ScanningCell: View {
    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .aspectRatio(210 / 297, contentMode: .fit)
                .overlay { ProgressView() }
                .frame(maxWidth: .infinity, minHeight: thumbnailHeight, maxHeight: thumbnailHeight)
            Text("Scanning…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
