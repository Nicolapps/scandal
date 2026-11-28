import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class ScannedPage: Identifiable {
    let id = UUID()
    let image: PageImage
    /// Clockwise, in quarter turns.
    var quarterTurns = 0
    /// Pages detected as blank are skipped (but kept, so they can be brought back).
    var isSkipped: Bool
    @ObservationIgnored var recognizedText: Task<[TextLine], Never>?
    @ObservationIgnored private var thumbnailCache: (turns: Int, image: CGImage)?

    init(image: PageImage, skipped: Bool) {
        self.image = image
        self.isSkipped = skipped
    }

    /// The thumbnail, turned the way the page is.
    var thumbnail: CGImage {
        let turns = quarterTurns
        if let cache = thumbnailCache, cache.turns == turns { return cache.image }
        let rotated = image.thumbnail.rotated(quarterTurns: turns) ?? image.thumbnail
        thumbnailCache = (turns, rotated)
        return rotated
    }

    func startTextRecognition() {
        guard recognizedText == nil else { return }
        let jpeg = image.jpeg
        recognizedText = Task.detached(priority: .utility) {
            TextRecognizer.recognize(jpeg: jpeg)
        }
    }
}

/// The pages scanned so far. Scanning again adds pages; saving or discarding starts over.
@MainActor
@Observable
final class ScanDocument {
    var pages: [ScannedPage] = []
    var title = ScanDocument.defaultTitle()
    var showsSkippedPages = false

    var isEmpty: Bool { pages.isEmpty }
    var includedPages: [ScannedPage] { pages.filter { !$0.isSkipped } }
    var visiblePages: [ScannedPage] { showsSkippedPages ? pages : includedPages }
    var skippedCount: Int { pages.count - includedPages.count }

    nonisolated static func defaultTitle(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Scan \(formatter.string(from: date))"
    }

    func append(_ page: ScannedPage) {
        if pages.isEmpty { title = Self.defaultTitle() }
        pages.append(page)
    }

    func remove(_ page: ScannedPage) {
        page.recognizedText?.cancel()
        pages.removeAll { $0.id == page.id }
    }

    func move(_ id: ScannedPage.ID, before target: ScannedPage.ID) {
        guard id != target, let from = pages.firstIndex(where: { $0.id == id }) else { return }
        let page = pages.remove(at: from)
        let to = pages.firstIndex(where: { $0.id == target }) ?? pages.endIndex
        // Dropping onto a later page puts it after that page, like in Photos.
        pages.insert(page, at: from <= to ? min(to + 1, pages.endIndex) : to)
    }

    func clear() {
        pages.forEach { $0.recognizedText?.cancel() }
        pages = []
        showsSkippedPages = false
        title = Self.defaultTitle()
    }

    /// Builds the PDF of the included pages, waiting for text recognition if it's on.
    func makePDF(recognizeText: Bool) async -> Data {
        var exportPages: [ExportPage] = []
        for page in includedPages {
            var text: [TextLine] = []
            if recognizeText {
                page.startTextRecognition()
                text = await page.recognizedText?.value ?? []
            }
            exportPages.append(ExportPage(image: page.image, quarterTurns: page.quarterTurns, text: text))
        }
        let title = title
        let pages = exportPages
        return await Task.detached(priority: .userInitiated) {
            PDFExporter.makePDF(pages: pages, title: title)
        }.value
    }
}

extension CGImage {
    /// The image rotated clockwise by `quarterTurns` × 90°.
    func rotated(quarterTurns: Int) -> CGImage? {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return self }
        let swap = !turns.isMultiple(of: 2)
        let newWidth = swap ? self.height : self.width
        let newHeight = swap ? self.width : self.height
        guard let context = CGContext(data: nil, width: newWidth, height: newHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        switch turns {
        case 1:
            context.translateBy(x: 0, y: CGFloat(newHeight))
            context.rotate(by: -.pi / 2)
        case 2:
            context.translateBy(x: CGFloat(newWidth), y: CGFloat(newHeight))
            context.rotate(by: .pi)
        default:
            context.translateBy(x: CGFloat(newWidth), y: 0)
            context.rotate(by: .pi / 2)
        }
        context.draw(self, in: CGRect(x: 0, y: 0, width: self.width, height: self.height))
        return context.makeImage()
    }
}
