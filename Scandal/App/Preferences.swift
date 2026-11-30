import Foundation

/// User preferences, stored in `UserDefaults` (and bound with `@AppStorage` in the settings view).
enum Preferences {
    static let colorModeKey = "colorMode"
    static let resolutionKey = "resolution"
    static let skipBlankPagesKey = "skipBlankPages"
    static let recognizeTextKey = "recognizeText"
    static let scannerColorKey = "scannerColor"

    private static let scannerKey = "scanner"
    private static let identityKey = "hostIdentity"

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

    static var recognizesText: Bool {
        UserDefaults.standard.object(forKey: recognizeTextKey) as? Bool ?? true
    }

    static var scanner: ScannerInfo? {
        get { load(scannerKey) }
        set { store(newValue, scannerKey) }
    }

    static var identity: HostIdentity? {
        get { load(identityKey) }
        set { store(newValue, identityKey) }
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
