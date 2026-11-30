import Foundation

extension ScannerInfo {
    /// The asset catalog picture of this scanner.
    var imageName: String { Self.imageName(model: model) }

    /// Black pictures for now: the scanner doesn't seem to report its color (the diagnostics
    /// screen is there to find out). Models without their own picture, including the iX1500,
    /// which looks like the iX1600, use the iX1600's.
    static func imageName(model: String?) -> String {
        let model = (model ?? "").lowercased()
        if model.contains("ix2500") { return "ScannerIX2500Black" }
        if model.contains("ix1300") { return "ScannerIX1300Black" }
        return "ScannerIX1600Black"
    }
}
