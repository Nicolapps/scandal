import Foundation

/// User preferences, stored in `UserDefaults` (and bound with `@AppStorage` in the settings view).
enum Preferences {
    static let colorModeKey = "colorMode"
    static let resolutionKey = "resolution"
    static let skipBlankPagesKey = "skipBlankPages"

    private static let scannerKey = "scanner"
    private static let identityKey = "hostIdentity"
    private static let hasChosenNameKey = "hasChosenName"
    private static let nameOnScannerKey = "nameOnScanner"

    static var scanSettings: ScanSettings {
        let defaults = UserDefaults.standard
        return ScanSettings(
            colorMode: defaults.string(forKey: colorModeKey).flatMap(ColorMode.init(rawValue:)) ?? .color,
            resolution: Resolution(rawValue: defaults.integer(forKey: resolutionKey)) ?? .high
        )
    }

    static var skipsBlankPages: Bool {
        UserDefaults.standard.object(forKey: skipBlankPagesKey) as? Bool ?? true
    }

    /// Text is always recognized (on the device), so PDFs are searchable.
    static var recognizesText: Bool { true }

    static var scanner: ScannerInfo? {
        get { load(scannerKey) }
        set { store(newValue, scannerKey) }
    }

    static var identity: HostIdentity? {
        get { load(identityKey) }
        set { store(newValue, identityKey) }
    }

    /// Whether this device's name was chosen, on the first screen. Once a scanner is set up, it was.
    static var hasChosenName: Bool {
        get { UserDefaults.standard.bool(forKey: hasChosenNameKey) || scanner != nil }
        set { UserDefaults.standard.set(newValue, forKey: hasChosenNameKey) }
    }

    /// The name the scanner last received, to tell whether a new one still has to be sent.
    static var nameOnScanner: String? {
        get { UserDefaults.standard.string(forKey: nameOnScannerKey) }
        set { UserDefaults.standard.set(newValue, forKey: nameOnScannerKey) }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func store<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
