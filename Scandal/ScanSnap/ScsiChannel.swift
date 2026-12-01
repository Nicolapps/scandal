import Foundation

/// SCSI sense data (REQUEST SENSE, 18 bytes).
struct Sense: Equatable {
    var key: UInt8
    var asc: UInt8
    var ascq: UInt8
    /// End of medium: set when a page (side) has been read completely.
    var eom: Bool
    /// For short reads: residual length (requested − delivered).
    var info: UInt32

    init(_ data: Bytes) {
        key = data.count > 2 ? data[2] & 0x0F : 0
        eom = data.count > 2 ? data[2] & 0x40 != 0 : false
        info = data.u32BE(at: 3)
        asc = data.count > 12 ? data[12] : 0
        ascq = data.count > 13 ? data[13] : 0
    }

    var isNoPaper: Bool { key == 3 && asc == 0x80 && ascq == 0x03 }

    /// Feed errors (sense 3/80/xx). 01 and 03 are confirmed on the iX1500; the rest follow SANE's fujitsu backend.
    var error: ScanSnapError? {
        guard key == 3, asc == 0x80 else {
            return key == 0 ? nil : .scsi(String(format: "sense %x/%02x/%02x", key, asc, ascq))
        }
        switch ascq {
        case 0x01: return .paperJam
        case 0x02: return .coverOpen
        case 0x03: return .noPaper
        case 0x07: return .doubleFeed
        case 0x33: return .rejected("the scan", 0x33)
        default: return .feedError(String(format: "code %02x", ascq))
        }
    }
}

/// Scan channel (TCP 53218): SCSI commands tunnelled over a persistent connection.
///
/// Request: client header with command 1 and the host IP in the extra field, then
/// u32 CDB length, u32 expected data length, u32 outgoing data length (required!), 4 × 0,
/// 16-byte CDB (zero padded), outgoing data.
/// Response: server header (status at 12: 2 = CHECK CONDITION), 24 × 0, data from byte 40.
final class ScsiChannel: @unchecked Sendable {
    static let port: UInt16 = 53218
    static let checkCondition: UInt32 = 2

    struct Response {
        var status: UInt32
        var data: Bytes
    }

    private let socket: TCPSocket
    private let mac: Bytes
    private let hostIP: Bytes
    /// Serializes commands: the protocol has no request IDs.
    private let queue = DispatchQueue(label: "Scandal.scsi")
    private let pollQueue = DispatchQueue(label: "Scandal.scsi.poll")
    private var pollTimer: DispatchSourceTimer?

    init(scannerIP: String, mac: Bytes) throws {
        let socket = try Wire.connect(to: scannerIP, port: Self.port, ioTimeout: 30)
        self.socket = socket
        self.mac = mac
        self.hostIP = socket.localAddress
    }

    deinit {
        pollTimer?.cancel()
        socket.close()
    }

    var localAddress: Bytes { hostIP }

    /// `quiet` leaves the exchange out of the log (for status polling).
    func command(_ cdb: Bytes, out: Bytes = [], inLength: Int = 0, quiet: Bool = false) throws -> Response {
        precondition((6...16).contains(cdb.count))
        var body = Bytes()
        body.appendU32BE(UInt32(cdb.count))
        body.appendU32BE(UInt32(inLength))
        body.appendU32BE(UInt32(out.count))
        body.appendU32BE(0)
        body += cdb + Bytes(zeros: 16 - cdb.count)
        body += out
        let frame = Wire.clientFrame(command: 1, mac: mac, body: body, extra: hostIP)
        return try queue.sync {
            if !quiet {
                Log.trace("→ scsi \(cdb.hex)", frame)
            }
            try socket.send(frame)
            let reply = try Wire.readFrame(from: socket, label: "scsi \(String(format: "%02x", cdb[0]))", quiet: quiet)
            guard reply.count >= 40 else {
                throw ScanSnapError.protocolError("short SCSI reply")
            }
            let data = reply.slice(40..<reply.count)
            guard data.count <= max(inLength, 0) else {
                throw ScanSnapError.protocolError("\(data.count) bytes for a read of \(inLength)")
            }
            return Response(status: Wire.status(of: reply), data: data)
        }
    }

    func requestSense() throws -> Sense {
        Sense(try command([0x03, 0, 0, 0, 0x12, 0], inLength: 0x12).data)
    }

    /// Runs a command; CHECK CONDITION becomes an error carrying the sense data.
    @discardableResult
    func checked(_ cdb: Bytes, out: Bytes = [], inLength: Int = 0, quiet: Bool = false) throws -> Response {
        let response = try command(cdb, out: out, inLength: inLength, quiet: quiet)
        if response.status == Self.checkCondition {
            let sense = try requestSense()
            throw sense.error ?? .scsi(String(format: "command %02x failed", cdb[0]))
        }
        if response.status != 0 {
            throw ScanSnapError.scsi(String(format: "command %02x status %d", cdb[0], response.status))
        }
        return response
    }

    /// The replies to the commands sent when connecting, kept as is for the diagnostics screen.
    struct Identification: Sendable {
        var inquiry: Bytes
        var vpdF0: Bytes
        var e7: Bytes
        var status: Bytes
    }

    /// First commands of ScanSnap Home on a fresh connection: INQUIRY, INQUIRY VPD f0, E7 (iX1500
    /// only), C2.
    @discardableResult
    func initialize() throws -> Identification {
        let inquiry = try checked([0x12, 0, 0, 0, 0x60, 0], inLength: 0x60).data
        let vpdF0 = try checked([0x12, 0x01, 0xF0, 0x00, 0x90, 0x00], inLength: 0x90).data
        // E7 comes from captures of an iX1500. An iX1600 answers it with CHECK CONDITION and then
        // closes the connection on the REQUEST SENSE that follows, so other models don't get it.
        // Its reply is only shown on the diagnostics screen.
        var e7 = Bytes()
        if inquiry.cString(16..<32).contains("iX1500") {
            e7 = try checked([0xE7, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x00], inLength: 0x0C).data
        }
        let status = try checked([0xC2, 0, 0, 0, 0, 0, 0, 0, 0x30, 0], inLength: 0x30).data
        return Identification(inquiry: inquiry, vpdF0: vpdF0, e7: e7, status: status)
    }

    /// C2 hardware status (0x30 bytes). ScanSnap Home polls it every 250 ms while idle.
    func hardwareStatus(quiet: Bool = false) throws -> HardwareStatus {
        HardwareStatus(try checked([0xC2, 0, 0, 0, 0, 0, 0, 0, 0x30, 0], inLength: 0x30, quiet: quiet).data)
    }

    /// Polls C2 in the background until `stopPolling()` or the first failure.
    func startPolling(interval: TimeInterval = 0.25, onStatus: @escaping @Sendable (HardwareStatus) -> Void,
                      onFailure: @escaping @Sendable (Error) -> Void) {
        stopPolling()
        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self, weak timer] in
            guard let self, let timer, !timer.isCancelled else { return }
            do {
                onStatus(try self.hardwareStatus(quiet: true))
            } catch {
                Log.info("Status polling stopped: \(error)")
                timer.cancel()
                onFailure(error)
            }
        }
        pollTimer = timer
        timer.resume()
    }

    /// Stops polling and waits for an in-flight request to finish.
    func stopPolling() {
        pollTimer?.cancel()
        pollTimer = nil
        pollQueue.sync {}
    }

    func close() {
        pollTimer?.cancel()
        pollTimer = nil
        socket.close()
    }
}

struct HardwareStatus: Equatable, Sendable {
    /// Byte 3, bit 7: the feeder is empty.
    var feederEmpty: Bool
    /// Bytes 32–39: the host currently selected on the touch panel.
    var selectedHostID: String

    init(_ data: Bytes) {
        feederEmpty = data.count > 3 ? data[3] & 0x80 != 0 : false
        selectedHostID = data.slice(32..<40).hex
    }
}
