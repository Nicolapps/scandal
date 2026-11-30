import SwiftUI

/// The scanned pages. Drag to reorder; right-click or long-press for more. Blank pages that were
/// skipped aren't shown.
struct PageGrid: View {
    @Environment(AppModel.self) private var model
    @Binding var previewPage: ScannedPage?

    private var document: ScanDocument { model.document }

    #if os(macOS)
    private static let columns = [GridItem(.adaptive(minimum: 130, maximum: 190), spacing: 20)]
    #else
    private static let columns = [GridItem(.adaptive(minimum: 96, maximum: 160), spacing: 14)]
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.isScanning {
                    ScanningHeader()
                } else {
                    PageCountTitle(count: document.includedPages.count)
                }
                LazyVGrid(columns: Self.columns, spacing: 20) {
                    ForEach(Array(document.includedPages.enumerated()), id: \.element.id) { index, page in
                        PageCell(page: page, number: index + 1)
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
                .animation(.default, value: document.includedPages.map(\.id))
            }
            .padding(20)
        }
        .background(Color.pageBackdrop)
    }

    @ViewBuilder
    private func menu(for page: ScannedPage) -> some View {
        Button("Rotate Left", systemImage: "rotate.left") { page.quarterTurns -= 1 }
        Button("Rotate Right", systemImage: "rotate.right") { page.quarterTurns += 1 }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            withAnimation { document.remove(page) }
        }
    }
}

/// "6 Pages". On the Mac it's the window title instead.
private struct PageCountTitle: View {
    let count: Int

    var body: some View {
        #if os(iOS)
        Text(count == 1 ? "1 Page" : "\(count) Pages")
            .font(.largeTitle.bold())
        #else
        EmptyView()
        #endif
    }
}

/// The scanner at work, above the pages.
private struct ScanningHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            ScannerPicture(model: model.scanner?.model)
                .frame(maxWidth: 220, maxHeight: 150)
            Text(model.isStopping ? "Finishing…" : "Scanning…")
                .font(.title2.bold())
                .padding(.top, 6)
            Text(progress)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var progress: String {
        switch model.document.includedPages.count {
        case 0: "Waiting for the first page"
        case 1: "1 page so far"
        case let count: "\(count) pages so far"
        }
    }
}

#if os(macOS)
private let thumbnailHeight: CGFloat = 190
#else
private let thumbnailHeight: CGFloat = 150
#endif

private struct PageCell: View {
    let page: ScannedPage
    let number: Int

    var body: some View {
        Image(decorative: page.thumbnail, scale: 1)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text("\(number)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(6)
            }
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            .frame(maxWidth: .infinity, minHeight: thumbnailHeight, maxHeight: thumbnailHeight)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(number)")
            .accessibilityAddTraits(.isButton)
    }
}

private struct ScanningCell: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .aspectRatio(210 / 297, contentMode: .fit)
            .overlay { ProgressView() }
            .frame(maxWidth: .infinity, minHeight: thumbnailHeight, maxHeight: thumbnailHeight)
            .accessibilityLabel("Scanning")
    }
}
