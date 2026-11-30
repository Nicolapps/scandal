import Foundation

/// The scanner's body color. As far as we know the scanner doesn't report it, so it's a setting.
enum ScannerColor: String, CaseIterable, Identifiable {
    case black
    case white

    var id: Self { self }

    var title: String {
        switch self {
        case .black: "Black"
        case .white: "White"
        }
    }
}

extension ScannerInfo {
    /// The asset catalog image of this scanner. Models without their own image (including the
    /// iX1500, which looks like the iX1600) use the iX1600's.
    func imageName(color: ScannerColor) -> String {
        let model = model.lowercased()
        if model.contains("ix2500") {
            return color == .white ? "ScannerIX2500White" : "ScannerIX2500Black"
        }
        if model.contains("ix1300") {
            return "ScannerIX1300Black" // No white image yet.
        }
        return color == .white ? "ScannerIX1600White" : "ScannerIX1600Black"
    }
}
