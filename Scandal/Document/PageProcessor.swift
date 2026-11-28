import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// A page image, ready to be shown and exported.
struct PageImage: @unchecked Sendable {
    /// JPEG, already cropped and upright.
    var jpeg: Data
    var pixelWidth: Int
    var pixelHeight: Int
    var dpi: Int
    var thumbnail: CGImage
    var isBlank: Bool

    /// Size in PDF points.
    var pointSize: CGSize {
        CGSize(width: CGFloat(pixelWidth) / CGFloat(dpi) * 72, height: CGFloat(pixelHeight) / CGFloat(dpi) * 72)
    }
}

/// Turns the scanner's raw JPEGs into pages:
/// - crops away the background around the paper (the scanner returns its whole scan area),
/// - rotates by 180° (pages arrive upside down),
/// - optionally drops color,
/// - detects blank pages.
enum PageProcessor {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func process(_ jpeg: Data, dpi: Int, grayscale: Bool) -> PageImage? {
        guard jpeg.count > 1000,
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let small = thumbnail(source, maxPixelSize: 1000),
              let bitmap = GrayBitmap(small)
        else { return nil }

        // Crop: find the paper in the small image, then map the box to full resolution.
        let paper = bitmap.paperBox() ?? CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        let sx = CGFloat(full.width) / CGFloat(bitmap.width)
        let sy = CGFloat(full.height) / CGFloat(bitmap.height)
        let crop = CGRect(x: paper.minX * sx, y: paper.minY * sy, width: paper.width * sx, height: paper.height * sy).integral
            .intersection(CGRect(x: 0, y: 0, width: full.width, height: full.height))
        let cropped = full.cropping(to: crop) ?? full
        let isBlank = bitmap.isBlank(in: paper)

        var image = CIImage(cgImage: cropped).oriented(.down)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        if grayscale {
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let quality = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8]
        guard let output = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: quality),
              let outputSource = CGImageSourceCreateWithData(output as CFData, nil),
              let preview = thumbnail(outputSource, maxPixelSize: 600)
        else { return nil }

        return PageImage(jpeg: output, pixelWidth: cropped.width, pixelHeight: cropped.height,
                         dpi: max(dpi, 50), thumbnail: preview, isBlank: isBlank)
    }

    static func thumbnail(_ source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func image(from jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// An 8-bit grayscale copy of an image, row 0 at the top.
struct GrayBitmap {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        guard w > 8, h > 8 else { return nil }
        var buffer = [UInt8](repeating: 0, count: w * h)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        pixels = buffer
    }

    // MARK: Cropping
    //
    // Port of github.com/elte0/scansnack (MIT): the background around the paper is slightly darker
    // (~235–240) than the paper itself (~252). Per column and per row, take a high percentile so that
    // text doesn't count, then find the bright span.

    private static let profilePercentile = 0.75
    private static let minContrast = 6
    private static let minFraction = 0.3

    /// The paper area (top-left origin, in pixels), or nil if it can't be found reliably.
    func paperBox() -> CGRect? {
        let xs = Self.span(columnProfile())
        let ys = Self.span(rowProfile())
        guard xs != nil || ys != nil else { return nil }
        // One pixel inwards, so that no shadow remains.
        let x0 = xs.map { $0.lowerBound + 1 } ?? 0
        let x1 = xs.map { min($0.upperBound - 1, width) } ?? width
        let y0 = ys.map { $0.lowerBound + 1 } ?? 0
        let y1 = ys.map { min($0.upperBound - 1, height) } ?? height
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private func columnProfile() -> [Int] {
        (0..<width).map { x in
            var histogram = [Int](repeating: 0, count: 256)
            for y in 0..<height { histogram[Int(pixels[y * width + x])] += 1 }
            return Self.percentile(histogram, Self.profilePercentile, total: height)
        }
    }

    private func rowProfile() -> [Int] {
        (0..<height).map { y in
            var histogram = [Int](repeating: 0, count: 256)
            let row = y * width
            for x in 0..<width { histogram[Int(pixels[row + x])] += 1 }
            return Self.percentile(histogram, Self.profilePercentile, total: width)
        }
    }

    private static func percentile(_ histogram: [Int], _ q: Double, total: Int) -> Int {
        let target = q * Double(total)
        var accumulated = 0
        for (value, count) in histogram.enumerated() {
            accumulated += count
            if Double(accumulated) >= target { return value }
        }
        return 255
    }

    private static func span(_ profile: [Int]) -> Range<Int>? {
        let n = profile.count
        guard n >= 16 else { return nil }
        let edge = max(2, n / 100)
        guard let background = (profile.prefix(edge) + profile.suffix(edge)).min() else { return nil }
        let middle = profile[(n / 4)..<(3 * n / 4)].sorted()
        // The brightest rows/columns: dense text pulls the median down.
        let paper = middle[Int(Double(middle.count) * 0.9)]
        guard paper - background >= minContrast else { return nil }
        let threshold = Double(paper + background) / 2
        guard let lo = profile.firstIndex(where: { Double($0) > threshold }),
              let last = profile.lastIndex(where: { Double($0) > threshold })
        else { return nil }
        let hi = last + 1
        guard Double(hi - lo) >= minFraction * Double(n) else { return nil }
        return lo..<hi
    }

    // MARK: Blank pages
    //
    // Counts "ink": pixels clearly darker than the paper, ignoring a margin (shadows, punch holes).
    // A truly blank side measures (almost) zero.

    func isBlank(in box: CGRect) -> Bool {
        let marginX = Int(box.width * 0.06), marginY = Int(box.height * 0.06)
        let x0 = Int(box.minX) + marginX, x1 = Int(box.maxX) - marginX
        let y0 = Int(box.minY) + marginY, y1 = Int(box.maxY) - marginY
        guard x1 > x0, y1 > y0, x0 >= 0, y0 >= 0, x1 <= width, y1 <= height else { return false }

        var histogram = [Int](repeating: 0, count: 256)
        for y in y0..<y1 {
            let row = y * width
            for x in x0..<x1 { histogram[Int(pixels[row + x])] += 1 }
        }
        let total = (x1 - x0) * (y1 - y0)
        let paper = Self.percentile(histogram, 0.5, total: total)
        guard paper >= 150 else { return false } // dark paper or a photo: not blank
        let inkLimit = max(paper - 40, 0)
        let ink = histogram[0..<inkLimit].reduce(0, +)
        return Double(ink) / Double(total) < 0.0001
    }
}
