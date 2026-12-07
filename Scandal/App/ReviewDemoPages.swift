#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Debug only: made-up scanned pages for the App Store screenshots (`-ReviewDemo pages`,
/// `scanning` and `preview`). Every name, address and number on them is invented.
enum ReviewDemoPages {
    /// A4 at 150 dpi.
    private static let dpi = 150
    private static let width = 1240
    private static let height = 1754

    static func make() -> [PageImage] {
        let a4 = (width, height)
        let drawings: [((Int, Int), (Canvas) -> Void)] = [
            (a4, invoice), (a4, letter), (a4, electricityBill), (a4, recipe),
            (a4, contract), (a4, signaturePage), ((620, 1500), receipt), (a4, notes),
        ]
        return drawings.compactMap { size, draw in render(width: size.0, height: size.1, draw) }
    }

    private static func render(width: Int, height: Int, _ draw: (Canvas) -> Void) -> PageImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        // Top-left origin, like a page.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(Canvas.rgb(0xFDFCFA))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(Canvas(context: context, width: CGFloat(width), height: CGFloat(height)))
        guard let image = context.makeImage() else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = PageProcessor.thumbnail(source, maxPixelSize: 1000)
        else { return nil }
        return PageImage(jpeg: data as Data, pixelWidth: width, pixelHeight: height, dpi: dpi, thumbnail: thumbnail, isBlank: false)
    }

    // MARK: Drawing

    struct Canvas {
        let context: CGContext
        let width: CGFloat
        let height: CGFloat

        static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }

        static let ink: UInt32 = 0x1F2328
        static let gray: UInt32 = 0x6B7280

        func fill(_ rect: CGRect, _ hex: UInt32, radius: CGFloat = 0) {
            context.setFillColor(Self.rgb(hex))
            if radius > 0 {
                context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.fillPath()
            } else {
                context.fill(rect)
            }
        }

        func circle(center: CGPoint, radius: CGFloat, _ hex: UInt32) {
            context.setFillColor(Self.rgb(hex))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }

        func line(from: CGPoint, to: CGPoint, _ hex: UInt32 = 0xD1D5DB, width: CGFloat = 2) {
            context.setStrokeColor(Self.rgb(hex))
            context.setLineWidth(width)
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        }

        private func font(_ size: CGFloat, bold: Bool, serif: Bool) -> CTFont {
            let name = serif ? (bold ? "Georgia-Bold" : "Georgia") : (bold ? "Helvetica-Bold" : "Helvetica")
            return CTFontCreateWithName(name as CFString, size, nil)
        }

        private func attributed(_ string: String, size: CGFloat, bold: Bool, serif: Bool, color: UInt32) -> CFAttributedString {
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font(size, bold: bold, serif: serif),
                kCTForegroundColorAttributeName: Self.rgb(color),
            ]
            return CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary)
        }

        /// Draws one line with its top at `y`. `align`: 0 left of x, 0.5 centered, 1 right of x.
        @discardableResult
        func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, serif: Bool = false,
                  color: UInt32 = ink, align: CGFloat = 0) -> CGFloat {
            let line = CTLineCreateWithAttributedString(attributed(string, size: size, bold: bold, serif: serif, color: color))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: x - width * align, y: y + ascent)
            CTLineDraw(line, context)
            context.restoreGState()
            return width
        }

        /// Wraps a paragraph into `maxWidth`; returns the y under it.
        @discardableResult
        func paragraph(_ string: String, x: CGFloat, y: CGFloat, maxWidth: CGFloat, size: CGFloat, serif: Bool = false,
                       color: UInt32 = ink, lineHeight: CGFloat = 1.45) -> CGFloat {
            let attributed = attributed(string, size: size, bold: false, serif: serif, color: color)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let length = CFAttributedStringGetLength(attributed)
            var start = 0
            var top = y
            while start < length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(maxWidth))
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                var ascent: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, nil, nil)
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = CGPoint(x: x, y: top + ascent)
                CTLineDraw(line, context)
                context.restoreGState()
                start += count
                top += size * lineHeight
            }
            return top
        }
    }

    // MARK: Pages

    private static let margin: CGFloat = 120

    private static func invoice(_ c: Canvas) {
        let m = margin
        c.fill(CGRect(x: m, y: 120, width: 84, height: 84), 0x2563EB, radius: 18)
        c.text("N", x: m + 42, y: 132, size: 58, bold: true, color: 0xFFFFFF, align: 0.5)
        c.text("Northwind Studio", x: m + 108, y: 128, size: 34, bold: true)
        c.text("Design & Illustration", x: m + 108, y: 172, size: 22, color: Canvas.gray)
        c.text("INVOICE", x: c.width - m, y: 124, size: 52, bold: true, color: 0x2563EB, align: 1)
        c.text("No. 2026-0412", x: c.width - m, y: 190, size: 22, color: Canvas.gray, align: 1)

        var y: CGFloat = 300
        c.text("Billed to", x: m, y: y, size: 20, bold: true, color: Canvas.gray)
        c.text("Date", x: 760, y: y, size: 20, bold: true, color: Canvas.gray)
        y += 34
        for (left, right) in [("Maple & Finch Bakery", "November 28, 2026"), ("14 Orchard Lane", ""), ("Springfield", "")] {
            c.text(left, x: m, y: y, size: 24)
            c.text(right, x: 760, y: y, size: 24)
            y += 34
        }
        c.text("Due", x: 760, y: 368 + 10, size: 20, bold: true, color: Canvas.gray)
        c.text("December 28, 2026", x: 760, y: 412, size: 24)

        y = 560
        c.fill(CGRect(x: m, y: y, width: c.width - 2 * m, height: 56), 0xEFF4FF, radius: 8)
        c.text("Description", x: m + 20, y: y + 16, size: 21, bold: true)
        c.text("Hours", x: 760, y: y + 16, size: 21, bold: true, align: 1)
        c.text("Amount", x: c.width - m - 20, y: y + 16, size: 21, bold: true, align: 1)
        y += 76
        let items = [
            ("Logo design and variations", "18", "1,620.00"),
            ("Packaging illustrations (4)", "26", "2,340.00"),
            ("Menu layout", "9", "810.00"),
            ("Shop window lettering", "6", "540.00"),
            ("Print preparation", "4", "360.00"),
        ]
        for (name, hours, amount) in items {
            c.text(name, x: m + 20, y: y, size: 23)
            c.text(hours, x: 760, y: y, size: 23, align: 1)
            c.text(amount, x: c.width - m - 20, y: y, size: 23, align: 1)
            y += 46
            c.line(from: CGPoint(x: m, y: y - 12), to: CGPoint(x: c.width - m, y: y - 12), 0xE5E7EB)
        }
        y += 30
        for (label, value, bold) in [("Subtotal", "5,670.00", false), ("Tax 8%", "453.60", false), ("Total", "6,123.60", true)] {
            c.text(label, x: 820, y: y, size: bold ? 28 : 23, bold: bold)
            c.text(value, x: c.width - m - 20, y: y, size: bold ? 28 : 23, bold: bold, align: 1)
            y += bold ? 48 : 40
        }
        c.fill(CGRect(x: 800, y: y - 6, width: c.width - m - 800, height: 4), 0x2563EB)

        c.text("Thank you for your business!", x: m, y: 1480, size: 26, bold: true, color: 0x2563EB)
        c.paragraph("Please pay by bank transfer within 30 days. Questions about this invoice? Write to hello@northwind.example.",
                    x: m, y: 1526, maxWidth: 800, size: 20, color: Canvas.gray)
    }

    private static func letter(_ c: Canvas) {
        let m = margin + 20
        c.circle(center: CGPoint(x: m + 34, y: 170), radius: 34, 0x0F766E)
        c.circle(center: CGPoint(x: m + 34, y: 170), radius: 16, 0xFDFCFA)
        c.text("Alder Mutual", x: m + 86, y: 140, size: 34, bold: true, serif: true, color: 0x0F766E)
        c.text("Home & Contents Insurance", x: m + 86, y: 182, size: 20, color: Canvas.gray)

        var y: CGFloat = 320
        for line in ["Sam Rivera", "22 Willow Street, Apt 3", "Riverside"] {
            c.text(line, x: m, y: y, size: 24, serif: true)
            y += 34
        }
        c.text("November 21, 2026", x: c.width - m, y: 320, size: 22, serif: true, color: Canvas.gray, align: 1)
        c.text("Policy HC-48213", x: c.width - m, y: 354, size: 22, serif: true, color: Canvas.gray, align: 1)

        y = 540
        c.text("Your renewal for 2027", x: m, y: y, size: 32, bold: true, serif: true)
        y += 80
        c.text("Dear Sam,", x: m, y: y, size: 24, serif: true)
        y += 56
        let paragraphs = [
            "Thank you for being with us for another year. Your home and contents policy renews on January 1, 2027, and there is nothing you need to do: your cover continues automatically.",
            "This year we have added cover for accidental damage to portable electronics at no extra cost. Your yearly premium stays at $412, paid monthly as before.",
            "Please check the enclosed summary of your cover. If anything has changed, such as a renovation or new valuables, let us know so that your home stays fully protected.",
        ]
        for text in paragraphs {
            y = c.paragraph(text, x: m, y: y, maxWidth: c.width - 2 * m, size: 24, serif: true, lineHeight: 1.6) + 28
        }
        y += 20
        c.text("Kind regards,", x: m, y: y, size: 24, serif: true)
        // A signature.
        let context = c.context
        context.setStrokeColor(Canvas.rgb(0x1E3A8A))
        context.setLineWidth(3)
        context.move(to: CGPoint(x: m, y: y + 130))
        context.addCurve(to: CGPoint(x: m + 90, y: y + 80), control1: CGPoint(x: m + 20, y: y + 60), control2: CGPoint(x: m + 70, y: y + 140))
        context.addCurve(to: CGPoint(x: m + 220, y: y + 110), control1: CGPoint(x: m + 120, y: y + 40), control2: CGPoint(x: m + 160, y: y + 150))
        context.addCurve(to: CGPoint(x: m + 300, y: y + 90), control1: CGPoint(x: m + 250, y: y + 90), control2: CGPoint(x: m + 280, y: y + 80))
        context.strokePath()
        c.text("Dana Whitfield, Customer Care", x: m, y: y + 160, size: 22, serif: true, color: Canvas.gray)

        c.line(from: CGPoint(x: m, y: 1600), to: CGPoint(x: c.width - m, y: 1600), 0x0F766E, width: 3)
        c.text("Alder Mutual · 1 Harbor Square · alder.example", x: c.width / 2, y: 1620, size: 18, color: Canvas.gray, align: 0.5)
    }

    private static func electricityBill(_ c: Canvas) {
        let m = margin
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: 220), 0xF59E0B)
        c.text("Brightline Energy", x: m, y: 80, size: 44, bold: true, color: 0xFFFFFF)
        c.text("Your electricity bill", x: m, y: 140, size: 24, color: 0xFFF7E6)
        c.text("November 2026", x: c.width - m, y: 96, size: 28, bold: true, color: 0xFFFFFF, align: 1)

        c.fill(CGRect(x: m, y: 290, width: c.width - 2 * m, height: 200), 0xFEF3C7, radius: 20)
        c.text("Amount due", x: m + 40, y: 330, size: 24, color: 0x92400E)
        c.text("$86.42", x: m + 40, y: 370, size: 72, bold: true, color: 0x78350F)
        c.text("Paid automatically on", x: c.width - m - 40, y: 340, size: 22, color: 0x92400E, align: 1)
        c.text("December 15", x: c.width - m - 40, y: 376, size: 32, bold: true, color: 0x78350F, align: 1)

        c.text("Your usage (kWh)", x: m, y: 560, size: 26, bold: true)
        let usage: [CGFloat] = [310, 290, 260, 220, 190, 170, 160, 175, 200, 240, 280, 335]
        let months = ["D", "J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N"]
        let base: CGFloat = 1000
        let barWidth: CGFloat = 56
        let gap = (c.width - 2 * m - barWidth * 12) / 11
        for (index, value) in usage.enumerated() {
            let x = m + CGFloat(index) * (barWidth + gap)
            let barHeight = value * 1.1
            c.fill(CGRect(x: x, y: base - barHeight, width: barWidth, height: barHeight), index == 11 ? 0xF59E0B : 0xFDE68A, radius: 8)
            c.text(months[index], x: x + barWidth / 2, y: base + 14, size: 20, color: Canvas.gray, align: 0.5)
        }
        c.text("335 kWh this month, 4% less than last November.", x: m, y: 1080, size: 22, color: Canvas.gray)

        var y: CGFloat = 1180
        c.text("Details", x: m, y: y, size: 26, bold: true)
        y += 56
        for (label, value) in [("Energy 335 kWh × $0.21", "70.35"), ("Network fee", "11.20"), ("Taxes", "4.87")] {
            c.text(label, x: m, y: y, size: 23)
            c.text(value, x: c.width - m, y: y, size: 23, align: 1)
            y += 44
            c.line(from: CGPoint(x: m, y: y - 10), to: CGPoint(x: c.width - m, y: y - 10), 0xE5E7EB)
        }
        c.text("Total", x: m, y: y + 6, size: 26, bold: true)
        c.text("$86.42", x: c.width - m, y: y + 6, size: 26, bold: true, align: 1)
        c.text("Account 7731-0294 · brightline.example", x: c.width / 2, y: 1640, size: 18, color: Canvas.gray, align: 0.5)
    }

    private static func recipe(_ c: Canvas) {
        let m = margin + 20
        c.fill(CGRect(x: 60, y: 60, width: c.width - 120, height: c.height - 120), 0xFFF8F0, radius: 24)
        c.text("Grandma’s Apple Cake", x: c.width / 2, y: 150, size: 54, bold: true, serif: true, color: 0x9A3412, align: 0.5)
        c.text("Serves 8  ·  1 hour", x: c.width / 2, y: 230, size: 24, serif: true, color: Canvas.gray, align: 0.5)
        // Apples.
        for (index, color) in [0xDC2626, 0x65A30D, 0xEA580C].enumerated() {
            let x = c.width / 2 + CGFloat(index - 1) * 110
            c.circle(center: CGPoint(x: x, y: 360), radius: 44, UInt32(color))
            c.fill(CGRect(x: x - 3, y: 300, width: 6, height: 26), 0x78350F, radius: 3)
        }
        var y: CGFloat = 470
        c.text("Ingredients", x: m, y: y, size: 30, bold: true, serif: true, color: 0x9A3412)
        y += 60
        for item in ["4 apples, peeled and sliced", "200 g flour", "150 g sugar", "3 eggs", "120 g melted butter",
                     "1 packet baking powder", "1 tsp cinnamon", "A pinch of salt"] {
            c.circle(center: CGPoint(x: m + 8, y: y + 14), radius: 6, 0x9A3412)
            c.text(item, x: m + 32, y: y, size: 25, serif: true)
            y += 42
        }
        y += 40
        c.text("Method", x: m, y: y, size: 30, bold: true, serif: true, color: 0x9A3412)
        y += 60
        let steps = [
            "Heat the oven to 180 °C and butter a round 24 cm tin.",
            "Beat the eggs with the sugar until pale, then stir in the melted butter.",
            "Fold in the flour, baking powder, cinnamon and salt.",
            "Pour into the tin and press the apple slices into the batter in circles.",
            "Bake for 40 to 45 minutes, until golden. Dust with icing sugar once cool.",
        ]
        for (index, step) in steps.enumerated() {
            c.text("\(index + 1).", x: m, y: y, size: 25, bold: true, serif: true, color: 0x9A3412)
            y = c.paragraph(step, x: m + 44, y: y, maxWidth: c.width - 2 * m - 44, size: 25, serif: true) + 14
        }
    }

    private static let legalese = [
        "The Tenant shall keep the premises clean and in good condition, and shall promptly report any damage or defect to the Landlord.",
        "Rent is payable monthly in advance, on the first day of each month, by bank transfer to the account designated by the Landlord.",
        "The Tenant may not sublet the premises, in whole or in part, without the prior written consent of the Landlord, which shall not be unreasonably withheld.",
        "Either party may end this agreement by giving three months’ written notice, effective at the end of any calendar month.",
        "The deposit shall be returned within thirty days of the end of the tenancy, less any amounts due for unpaid rent or damage beyond normal wear.",
    ]

    private static func contract(_ c: Canvas) {
        let m = margin + 20
        c.text("RESIDENTIAL LEASE AGREEMENT", x: c.width / 2, y: 150, size: 38, bold: true, serif: true, align: 0.5)
        c.line(from: CGPoint(x: m, y: 220), to: CGPoint(x: c.width - m, y: 220), Canvas.ink, width: 2)
        var y: CGFloat = 270
        y = c.paragraph("This agreement is made on November 3, 2026, between Harbor View Properties (the “Landlord”) and Sam Rivera (the “Tenant”) for the apartment at 22 Willow Street, Apt 3.",
                        x: m, y: y, maxWidth: c.width - 2 * m, size: 23, serif: true, lineHeight: 1.6) + 30
        for (index, clause) in legalese.enumerated() {
            c.text("\(index + 1). \(["Care of the premises", "Rent", "Subletting", "Notice", "Deposit"][index])",
                   x: m, y: y, size: 24, bold: true, serif: true)
            y = c.paragraph(clause, x: m, y: y + 40, maxWidth: c.width - 2 * m, size: 23, serif: true, lineHeight: 1.6) + 26
        }
        c.text("Page 1 of 2", x: c.width / 2, y: 1640, size: 18, serif: true, color: Canvas.gray, align: 0.5)
    }

    private static func signaturePage(_ c: Canvas) {
        let m = margin + 20
        var y: CGFloat = 150
        for (index, clause) in legalese.reversed().prefix(3).enumerated() {
            c.text("\(index + 6). \(["Inspection", "Utilities", "Entire agreement"][index])", x: m, y: y, size: 24, bold: true, serif: true)
            y = c.paragraph(clause, x: m, y: y + 40, maxWidth: c.width - 2 * m, size: 23, serif: true, lineHeight: 1.6) + 26
        }
        y += 120
        let context = c.context
        for (index, name) in ["Landlord: Harbor View Properties", "Tenant: Sam Rivera"].enumerated() {
            let x = index == 0 ? m : c.width / 2 + 30
            let lineWidth = c.width / 2 - m - 30
            context.setStrokeColor(Canvas.rgb(0x1E3A8A))
            context.setLineWidth(3)
            context.move(to: CGPoint(x: x + 10, y: y + 70))
            context.addCurve(to: CGPoint(x: x + 120 + CGFloat(index) * 30, y: y + 30),
                             control1: CGPoint(x: x + 40, y: y), control2: CGPoint(x: x + 80, y: y + 110))
            context.addCurve(to: CGPoint(x: x + 260, y: y + 60),
                             control1: CGPoint(x: x + 160, y: y + 10), control2: CGPoint(x: x + 200, y: y + 90))
            context.strokePath()
            c.line(from: CGPoint(x: x, y: y + 100), to: CGPoint(x: x + lineWidth, y: y + 100), Canvas.ink, width: 2)
            c.text(name, x: x, y: y + 116, size: 20, serif: true, color: Canvas.gray)
            c.text("Date: November 3, 2026", x: x, y: y + 148, size: 20, serif: true, color: Canvas.gray)
        }
        c.text("Page 2 of 2", x: c.width / 2, y: 1640, size: 18, serif: true, color: Canvas.gray, align: 0.5)
    }

    private static func receipt(_ c: Canvas) {
        let m: CGFloat = 50
        c.text("CORNER MARKET", x: c.width / 2, y: 90, size: 34, bold: true, align: 0.5)
        c.text("8 Station Road", x: c.width / 2, y: 140, size: 20, color: Canvas.gray, align: 0.5)
        c.text("12/02/2026  17:48", x: c.width / 2, y: 172, size: 20, color: Canvas.gray, align: 0.5)
        var y: CGFloat = 250
        let items = [("Sourdough loaf", "4.50"), ("Free-range eggs", "3.80"), ("Whole milk 1L", "1.35"), ("Apples 1kg", "2.90"),
                     ("Coffee beans", "9.95"), ("Cheddar", "4.20"), ("Tomatoes", "2.75"), ("Olive oil", "7.60"),
                     ("Pasta", "1.80"), ("Basil", "1.50")]
        for (name, price) in items {
            c.text(name, x: m, y: y, size: 24)
            c.text(price, x: c.width - m, y: y, size: 24, align: 1)
            y += 44
        }
        c.line(from: CGPoint(x: m, y: y + 10), to: CGPoint(x: c.width - m, y: y + 10), Canvas.ink, width: 2)
        y += 34
        c.text("TOTAL", x: m, y: y, size: 30, bold: true)
        c.text("40.35", x: c.width - m, y: y, size: 30, bold: true, align: 1)
        y += 60
        c.text("Card  •••• 4821", x: m, y: y, size: 22, color: Canvas.gray)
        y += 100
        // A barcode.
        var x = m + 40
        var seed: UInt32 = 7
        while x < c.width - m - 40 {
            seed = seed &* 1_103_515_245 &+ 12345
            let barWidth = CGFloat(2 + (seed >> 16) % 6)
            c.fill(CGRect(x: x, y: y, width: barWidth, height: 110), Canvas.ink)
            x += barWidth + CGFloat(2 + (seed >> 20) % 5)
        }
        c.text("Thank you!", x: c.width / 2, y: y + 160, size: 26, bold: true, align: 0.5)
    }

    private static func notes(_ c: Canvas) {
        let m = margin
        // Ruled paper with a margin line.
        var y: CGFloat = 220
        while y < c.height - 80 {
            c.line(from: CGPoint(x: 0, y: y), to: CGPoint(x: c.width, y: y), 0xBFDBFE, width: 2)
            y += 64
        }
        c.line(from: CGPoint(x: m + 60, y: 0), to: CGPoint(x: m + 60, y: c.height), 0xFCA5A5, width: 3)
        for hole in [0.2, 0.5, 0.8] {
            c.circle(center: CGPoint(x: 60, y: c.height * hole), radius: 22, 0xE5E7EB)
        }
        let x = m + 90
        c.text("Kitchen renovation — to do", x: x, y: 172, size: 38, bold: true, color: 0x1E3A8A)
        let lines = ["Measure the wall for the new shelves", "Get 3 quotes for the countertop",
                     "Pick tiles (white or sage green?)", "Order the extractor hood", "Book the electrician for the 14th",
                     "Move the fridge to the left", "Paint: two coats, ceiling first", "Ask Jamie about the old sink"]
        y = 236
        for (index, line) in lines.enumerated() {
            let done = index < 3
            c.context.setStrokeColor(Canvas.rgb(0x1E3A8A))
            c.context.setLineWidth(3)
            c.context.stroke(CGRect(x: x, y: y + 8, width: 30, height: 30))
            if done {
                c.context.move(to: CGPoint(x: x + 5, y: y + 22))
                c.context.addLine(to: CGPoint(x: x + 14, y: y + 33))
                c.context.addLine(to: CGPoint(x: x + 30, y: y + 4))
                c.context.strokePath()
            }
            c.text(line, x: x + 50, y: y + 6, size: 30, color: done ? 0x64748B : 0x1E3A8A)
            if done {
                c.line(from: CGPoint(x: x + 50, y: y + 24), to: CGPoint(x: x + 50 + CGFloat(line.count) * 14.5, y: y + 24), 0x64748B, width: 2)
            }
            y += 128
        }
    }
}
#endif
