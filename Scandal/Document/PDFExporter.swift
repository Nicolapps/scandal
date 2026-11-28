import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Vision

/// A line of recognized text. `box` is normalized with the origin at the bottom left, which is
/// exactly how PDF page coordinates work.
struct TextLine: Sendable {
    var text: String
    var box: CGRect
}

enum TextRecognizer {
    /// On-device text recognition (Vision). Never fails; returns no lines if nothing is found.
    static func recognize(jpeg: Data) -> [TextLine] {
        guard let image = PageProcessor.image(from: jpeg) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return TextLine(text: candidate.string, box: observation.boundingBox)
        }
    }
}

struct ExportPage: @unchecked Sendable {
    var image: PageImage
    /// Clockwise, in quarter turns.
    var quarterTurns: Int
    var text: [TextLine]
}

/// Builds the PDF. Page images are embedded as the JPEGs they are (no re-encoding), and recognized
/// text is drawn invisibly on top so the PDF is searchable and selectable.
enum PDFExporter {
    static func makePDF(pages: [ExportPage], title: String) -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Scandal"]
        guard let context = CGContext(consumer: consumer, mediaBox: nil, info as CFDictionary) else { return Data() }

        for page in pages {
            guard let provider = CGDataProvider(data: page.image.jpeg as CFData),
                  let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { continue }

            let size = page.image.pointSize
            let turns = ((page.quarterTurns % 4) + 4) % 4
            var mediaBox = CGRect(origin: .zero, size: turns.isMultiple(of: 2) ? size : CGSize(width: size.height, height: size.width))
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            context.saveGState()
            switch turns {
            case 1:
                context.translateBy(x: 0, y: mediaBox.height)
                context.rotate(by: -.pi / 2)
            case 2:
                context.translateBy(x: mediaBox.width, y: mediaBox.height)
                context.rotate(by: .pi)
            case 3:
                context.translateBy(x: mediaBox.width, y: 0)
                context.rotate(by: .pi / 2)
            default:
                break
            }
            context.draw(image, in: CGRect(origin: .zero, size: size))
            drawInvisibleText(page.text, in: size, context: context)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private static func drawInvisibleText(_ lines: [TextLine], in size: CGSize, context: CGContext) {
        guard !lines.isEmpty else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        for line in lines where !line.text.isEmpty {
            let rect = CGRect(x: line.box.minX * size.width, y: line.box.minY * size.height,
                              width: line.box.width * size.width, height: line.box.height * size.height)
            guard rect.width > 1, rect.height > 1 else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, rect.height * 0.8, nil)
            let attributed = NSAttributedString(string: line.text,
                                                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            var descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, &descent, nil))
            guard width > 0 else { continue }

            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: rect.minX, y: rect.minY + descent)
            context.scaleBy(x: rect.width / width, y: 1)
            context.textPosition = .zero
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
        context.restoreGState()
    }
}
