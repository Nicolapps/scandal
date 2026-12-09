import Foundation

/// What a scanner says about itself during a session. The bytes are kept as they are, so that
/// fields we don't decode yet (for example the body color) can be found by comparing scanners.
struct ScannerDiagnostics: Sendable {
    /// Replies to INQUIRY, INQUIRY VPD f0, E7 and C2, sent when the session opened.
    var identification: ScsiChannel.Identification?
    /// The raw reply to control command 0x13 (the scanner's name and more).
    var deviceInfo: Bytes?
    /// The 0x0100 JSON (users and profiles), pretty-printed, with the profiles left out.
    var usersJSON: String?
}

/// A plain-text report of everything Scandal can read from the scanner, to copy or share.
enum DiagnosticsReport {
    static func make(scanner: ScannerInfo?, discoveryReply: Bytes?, session: ScannerDiagnostics?,
                     appVersion: String, date: Date = Date()) -> String {
        var out: [String] = []
        out.append("Scandal scanner diagnostics")
        out.append("Date: \(ISO8601DateFormatter().string(from: date))")
        out.append("App: \(appVersion)")
        out.append("System: \(ProcessInfo.processInfo.operatingSystemVersionString)")

        section(&out, "Scanner (as saved)")
        if let scanner {
            out.append("Model: \(scanner.model)")
            out.append("Name: \(scanner.name)")
            out.append("Serial: \(scanner.serial)")
            out.append("MAC: \(scanner.mac)")
            out.append("IP address: \(scanner.ip)")
        } else {
            out.append("No scanner set up.")
        }

        section(&out, "Discovery reply (UDP 52217)")
        if let discoveryReply {
            out.append(hexDump(discoveryReply))
        } else {
            out.append("No reply. The scanner may be off, or busy with another device.")
        }

        guard let session else {
            section(&out, "Session")
            #if os(macOS)
            out.append("Not connected. Connect to the scanner, then click Read Again to read the rest.")
            #else
            out.append("Not connected. Connect to the scanner, then tap Read Again to read the rest.")
            #endif
            return out.joined(separator: "\n")
        }

        if let id = session.identification {
            section(&out, "INQUIRY")
            out.append("Vendor: \(ascii(id.inquiry.slice(8..<16)))")
            out.append("Product: \(ascii(id.inquiry.slice(16..<32)))")
            out.append("Revision: \(ascii(id.inquiry.slice(32..<36)))")
            out.append(hexDump(id.inquiry))
            section(&out, "INQUIRY VPD page f0")
            out.append(hexDump(id.vpdF0))
            section(&out, "E7")
            out.append(id.e7.isEmpty ? "Not sent (iX1500 only)" : hexDump(id.e7))
            section(&out, "C2 hardware status (when connecting)")
            out.append(hexDump(id.status))
        }

        section(&out, "Control 0x13 (device info)")
        out.append(session.deviceInfo.map(hexDump) ?? "No reply.")

        section(&out, "Control 0x0100 (users, profiles left out)")
        out.append(session.usersJSON ?? "No reply.")

        return out.joined(separator: "\n")
    }

    /// Offset, 16 bytes in hex, and their printable ASCII.
    static func hexDump(_ bytes: Bytes) -> String {
        guard !bytes.isEmpty else { return "(empty)" }
        var lines: [String] = []
        var offset = 0
        while offset < bytes.count {
            let row = bytes.slice(offset..<offset + 16)
            let hex = row.map { String(format: "%02x", $0) }.joined(separator: " ")
            let text = String(row.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%04x  ", offset) + hex.padding(toLength: 47, withPad: " ", startingAt: 0) + "  " + text)
            offset += 16
        }
        return lines.joined(separator: "\n")
    }

    private static func ascii(_ bytes: Bytes) -> String {
        String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces.union(.controlCharacters))
    }

    private static func section(_ out: inout [String], _ title: String) {
        out.append("")
        out.append("== \(title) ==")
    }
}
