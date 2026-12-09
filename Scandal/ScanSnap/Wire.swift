import Foundation

/// TCP framing of the ScanSnap iX1500/iX1600 Wi-Fi protocol.
///
/// Every frame starts with `u32 BE length (including header) | "ssNR"`.
/// Client → scanner header (32 bytes): length, magic, u32 command, u32 0, 6-byte host MAC, u16 0,
/// 4-byte extra field (scan channel: host IP), u32 0.
/// Scanner → client header (16 bytes): length, magic, u32 0, u32 status.
/// The scanner greets every new connection with a bare 16-byte frame and must be read first.
///
/// Sources: github.com/elte0/scansnack (docs/protocol-ix1500.md) and
/// github.com/appositeit/panelbeater (docs/PROTOCOL.md), both reverse-engineered from an iX1500.
enum Wire {
    static let magic: Bytes = Array("ssNR".utf8)
    static let clientHeaderLength = 32
    static let serverHeaderLength = 16
    /// Largest frame accepted: one image read (up to 0x300000) plus headers, with headroom.
    static let maxFrameLength = 0x400000

    static func clientFrame(command: UInt32, mac: Bytes, body: Bytes = [], extra: Bytes = [0, 0, 0, 0]) -> Bytes {
        precondition(mac.count == 6 && extra.count == 4)
        var frame = Bytes()
        frame.reserveCapacity(clientHeaderLength + body.count)
        frame.appendU32BE(UInt32(clientHeaderLength + body.count))
        frame += magic
        frame.appendU32BE(command)
        frame.appendU32BE(0)
        frame += mac
        frame.appendU16BE(0)
        frame += extra
        frame.appendU32BE(0)
        frame += body
        return frame
    }

    static func readFrame(from socket: TCPSocket, label: String = "", quiet: Bool = false) throws -> Bytes {
        let head = try socket.receive(exactly: 8)
        let length = Int(head.u32BE(at: 0))
        guard head.slice(4..<8) == magic else {
            Log.info("Unexpected frame start \(head.hex)")
            throw ScanSnapError.unsupportedScanner
        }
        guard length >= serverHeaderLength, length <= maxFrameLength else {
            throw ScanSnapError.protocolError("Unexpected frame length \(length)")
        }
        let rest = try socket.receive(exactly: length - 8)
        if !quiet {
            Log.trace("← \(label)", head + rest.slice(0..<min(rest.count, 88)), length: length)
        }
        return head + rest
    }

    /// Opens a connection and reads the scanner's greeting.
    static func connect(to host: String, port: UInt16, ioTimeout: TimeInterval) throws -> TCPSocket {
        let socket = try TCPSocket(host: host, port: port, ioTimeout: ioTimeout)
        do {
            let greeting = try readFrame(from: socket, label: "greeting :\(port)")
            guard greeting.count == serverHeaderLength else {
                throw ScanSnapError.protocolError("Unexpected greeting")
            }
        } catch {
            socket.close()
            throw error
        }
        return socket
    }

    /// The status word of a reply. Replies carry it at offset 12; a few error replies observed by
    /// other implementations put a negative value at offset 8, so both are checked.
    static func status(of frame: Bytes) -> UInt32 {
        let at8 = frame.u32BE(at: 8)
        if at8 >= 0x8000_0000 { return at8 }
        return frame.u32BE(at: 12)
    }

    static func isError(_ status: UInt32) -> Bool {
        status >= 0x8000_0000
    }
}

enum ScanSnapError: LocalizedError, Equatable {
    case connectionFailed(String)
    case connectionLost
    case timeout
    case unsupportedScanner
    case protocolError(String)
    /// 0x11 refused with `fffffff9`: another computer is selected on the touch panel.
    case notSelected
    /// 0x11 refused with `fffffffc`: the scanner is busy (pairing, or connected over USB).
    case busy
    case rejected(String, UInt32)
    case noPaper
    case paperJam
    case doubleFeed
    case coverOpen
    case feedError(String)
    case scsi(String)

    var errorDescription: String? {
        switch self {
        case .connectionFailed, .timeout:
            "The scanner can’t be reached. Make sure it’s turned on and on the same Wi-Fi network."
        case .connectionLost:
            "The connection to the scanner was lost."
        case .unsupportedScanner:
            "Scandal doesn’t work with this scanner. It works with the ScanSnap iX1600 and iX1500."
        case .protocolError(let detail):
            "The scanner sent an unexpected reply (\(detail))."
        case .notSelected:
            "This \(AppModel.deviceKind) isn’t selected on the scanner’s touchscreen."
        case .busy:
            "The scanner is busy. If it’s connected with a USB cable, unplug the cable."
        case .rejected(let what, let status):
            "The scanner refused \(what) (status \(String(format: "%08x", status)))."
        case .noPaper:
            "There’s no paper in the scanner."
        case .paperJam:
            "Paper jam. Open the scanner, remove the paper, and try again."
        case .doubleFeed:
            "Several sheets were fed at once. Reload the remaining pages and scan again."
        case .coverOpen:
            "The scanner’s cover is open."
        case .feedError(let detail):
            "The scanner couldn’t feed the paper (\(detail))."
        case .scsi(let detail):
            "The scan failed (\(detail))."
        }
    }
}

/// What Scandal said to the scanner and what came back, kept in memory so that a failure can be
/// shown and shared (the setup screen's Details). Frames are cut short; status polling is left out.
enum Log {
    #if DEBUG
    static let isTracing = ProcessInfo.processInfo.environment["SCANDAL_TRACE"] != nil
    #else
    static let isTracing = false
    #endif

    private static let maxLines = 2000
    private static let start = Date()
    private static let lines = Atomic<[String]>([])

    /// `length` is the whole frame's, when `frame` is only its start.
    static func trace(_ direction: String, _ frame: Bytes, length: Int? = nil) {
        let line = "\(direction) \(length ?? frame.count) \(frame.slice(0..<min(frame.count, 96)).hex)"
        record(line)
        if isTracing {
            print("[scanner] \(line)")
        }
    }

    static func info(_ message: @autoclosure () -> String) {
        let message = message()
        record(message)
        #if DEBUG
        print("[scanner] \(message)")
        #endif
    }

    /// Everything recorded since launch (or since `clear()`), oldest first.
    static var transcript: String {
        lines.value.joined(separator: "\n")
    }

    static func clear() {
        lines.value = []
    }

    private static func record(_ line: String) {
        let stamped = String(format: "%8.3f ", Date().timeIntervalSince(start)) + line
        lines.mutate { lines in
            lines.append(stamped)
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        }
    }
}
