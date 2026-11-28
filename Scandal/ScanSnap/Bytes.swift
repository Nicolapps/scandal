import Foundation

typealias Bytes = [UInt8]

/// Big- and little-endian helpers for building and parsing protocol frames.
extension Array where Element == UInt8 {
    init(zeros count: Int) {
        self.init(repeating: 0, count: count)
    }

    init?(hex: String) {
        let chars = Array(hex.utf8)
        guard chars.count.isMultiple(of: 2) else { return nil }
        var out = Bytes()
        out.reserveCapacity(chars.count / 2)
        var index = 0
        while index < chars.count {
            guard let hi = Self.nibble(chars[index]), let lo = Self.nibble(chars[index + 1]) else { return nil }
            out.append(hi << 4 | lo)
            index += 2
        }
        self = out
    }

    private static func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Reading

    func u16BE(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[offset]) << 8 | UInt16(self[offset + 1])
    }

    func u32BE(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(self[offset]) << 24 | UInt32(self[offset + 1]) << 16
            | UInt32(self[offset + 2]) << 8 | UInt32(self[offset + 3])
    }

    func u32LE(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(self[offset + 3]) << 24 | UInt32(self[offset + 2]) << 16
            | UInt32(self[offset + 1]) << 8 | UInt32(self[offset])
    }

    /// Bytes in `range`, clamped to the array.
    func slice(_ range: Range<Int>) -> Bytes {
        let lower = Swift.min(Swift.max(range.lowerBound, 0), count)
        let upper = Swift.min(Swift.max(range.upperBound, lower), count)
        return Bytes(self[lower..<upper])
    }

    /// A NUL-terminated ASCII string inside `range`, trimmed.
    func cString(_ range: Range<Int>) -> String {
        let raw = slice(range)
        let end = raw.firstIndex(of: 0) ?? raw.endIndex
        return String(decoding: raw[..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Writing

    mutating func appendU16BE(_ value: UInt16) {
        append(UInt8(value >> 8 & 0xFF))
        append(UInt8(value & 0xFF))
    }

    mutating func appendU32BE(_ value: UInt32) {
        append(UInt8(value >> 24 & 0xFF))
        append(UInt8(value >> 16 & 0xFF))
        append(UInt8(value >> 8 & 0xFF))
        append(UInt8(value & 0xFF))
    }

    mutating func appendU32LE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8 & 0xFF))
        append(UInt8(value >> 16 & 0xFF))
        append(UInt8(value >> 24 & 0xFF))
    }

    mutating func put(_ bytes: Bytes, at offset: Int) {
        for (i, byte) in bytes.enumerated() where offset + i < count {
            self[offset + i] = byte
        }
    }

    mutating func putU16BE(_ value: UInt16, at offset: Int) {
        put([UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)], at: offset)
    }

    mutating func putU32BE(_ value: UInt32, at offset: Int) {
        put([UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)], at: offset)
    }
}

/// IPv4 address helpers. Addresses travel in network byte order (4 bytes) inside frames.
enum IPv4 {
    static func bytes(_ address: String) -> Bytes? {
        let parts = address.split(separator: ".")
        guard parts.count == 4 else { return nil }
        var out = Bytes()
        for part in parts {
            guard let value = UInt8(part) else { return nil }
            out.append(value)
        }
        return out
    }

    static func string(_ bytes: Bytes) -> String {
        guard bytes.count >= 4 else { return "0.0.0.0" }
        return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
    }

    static func value(_ bytes: Bytes) -> UInt32 {
        bytes.u32BE(at: 0)
    }

    static func bytes(_ value: UInt32) -> Bytes {
        var out = Bytes()
        out.appendU32BE(value)
        return out
    }

    static func isValid(_ address: String) -> Bool {
        bytes(address) != nil
    }
}
