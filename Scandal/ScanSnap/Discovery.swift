import Foundation

/// A scanner that answered a discovery probe.
struct ScannerInfo: Codable, Hashable, Identifiable, Sendable {
    var ip: String
    var name: String
    var model: String
    var serial: String
    var mac: String

    var id: String { serial.isEmpty ? mac : serial }

    /// "iX1600" from "ScanSnap iX1600".
    var shortModel: String {
        let trimmed = model.replacingOccurrences(of: "ScanSnap", with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "ScanSnap" : trimmed
    }
}

/// UDP discovery on port 52217.
///
/// Probe (32 bytes): 4-byte tag, u32 sequence, host IP, host MAC, u32 0, u16 reply port, u16 flag, 6 × 0.
/// Reply (144 bytes): "ssNR", scanner IP at 16, ports at 20/24, MAC at 28, name at 40 (64 B),
/// model at 104 (16 B), paired host ID at 124 (8 B), serial at 132 (12 B).
///
/// The scanner reliably answers unicast probes but often ignores broadcasts, and it stays silent
/// while another host holds a session — so we sweep the subnet with unicast probes as well.
enum Discovery {
    static let port: UInt16 = 52217
    static let heartbeatFlag: UInt16 = 0x1000
    private static let probes: [(tag: String, flag: UInt16)] = [("VENS", 0x0010), ("ssNR", 0x0100), ("V2ss", 0x1000)]

    static func probe(tag: String, flag: UInt16, hostIP: Bytes, hostMAC: Bytes, replyPort: UInt16, sequence: UInt32 = 0) -> Bytes {
        var packet = Array(tag.utf8)
        packet.appendU32BE(sequence)
        packet += hostIP
        packet += hostMAC
        packet.appendU32BE(0)
        packet.appendU16BE(replyPort)
        packet.appendU16BE(flag)
        packet += Bytes(zeros: 6)
        return packet
    }

    static func parseReply(_ data: Bytes, from sender: String) -> ScannerInfo? {
        guard data.count >= 144, data.slice(0..<4) == Wire.magic else { return nil }
        let ip = IPv4.string(data.slice(16..<20))
        return ScannerInfo(
            ip: ip == "0.0.0.0" ? sender : ip,
            name: data.cString(40..<104),
            model: data.cString(104..<120),
            serial: data.cString(132..<144),
            mac: data.slice(28..<34).map { String(format: "%02x", $0) }.joined(separator: ":")
        )
    }

    /// Looks for scanners on all local networks. Blocking; takes about `duration` seconds, or returns
    /// early (with what was found so far) once `shouldStop` returns true.
    static func search(hostMAC: Bytes, duration: TimeInterval = 2.5,
                       shouldStop: () -> Bool = { false }) -> [ScannerInfo] {
        let networks = LocalNetwork.current()
        guard !networks.isEmpty, let socket = try? UDPSocket(broadcast: true) else { return [] }
        defer { socket.close() }

        func sweep() {
            for network in networks {
                let hostIP = IPv4.bytes(network.address)
                // Broadcasts may be refused by the platform (iOS needs a special entitlement); that's fine.
                for (tag, flag) in probes {
                    let packet = probe(tag: tag, flag: flag, hostIP: hostIP, hostMAC: hostMAC, replyPort: socket.port)
                    socket.send(packet, to: IPv4.string(IPv4.bytes(network.broadcast)), port: port)
                    socket.send(packet, to: "255.255.255.255", port: port)
                }
                let unicast = probe(tag: "ssNR", flag: 0x0100, hostIP: hostIP, hostMAC: hostMAC, replyPort: socket.port)
                for host in network.hosts {
                    socket.send(unicast, to: IPv4.string(IPv4.bytes(host)), port: port)
                }
            }
        }

        var found: [String: ScannerInfo] = [:]
        guard !shouldStop() else { return [] }
        let start = Date()
        sweep()
        var resent = false
        while Date().timeIntervalSince(start) < duration, !shouldStop() {
            // Sweep a second time halfway through, since UDP may drop packets.
            if !resent, Date().timeIntervalSince(start) > duration / 2 {
                sweep()
                resent = true
            }
            guard let reply = try? socket.receive(timeout: 0.1) else { continue }
            if let info = parseReply(reply.data, from: reply.from) {
                found[info.ip] = info
            }
        }
        return found.values.sorted { $0.name < $1.name }
    }

    /// Probes a single address. Returns nil if nothing answers (which can also mean that another
    /// host holds a session with the scanner).
    static func probe(ip: String, hostMAC: Bytes, timeout: TimeInterval = 1.5) -> ScannerInfo? {
        guard let reply = probeReply(ip: ip, hostMAC: hostMAC, timeout: timeout) else { return nil }
        return parseReply(reply.data, from: reply.from)
    }

    /// Probes a single address and returns the raw reply (for the diagnostics screen and `probe`).
    static func probeReply(ip: String, hostMAC: Bytes, timeout: TimeInterval = 1.5) -> (data: Bytes, from: String)? {
        guard let socket = try? UDPSocket() else { return nil }
        defer { socket.close() }
        let hostIP = LocalNetwork.current().first.map { IPv4.bytes($0.address) } ?? Bytes(zeros: 4)
        let packet = probe(tag: "ssNR", flag: 0x0100, hostIP: hostIP, hostMAC: hostMAC, replyPort: socket.port)
        let deadline = Date().addingTimeInterval(timeout)
        socket.send(packet, to: ip, port: port)
        while Date() < deadline {
            guard let reply = try? socket.receive(timeout: 0.2) else { continue }
            if parseReply(reply.data, from: reply.from) != nil { return (reply.data, reply.from) }
        }
        return nil
    }
}

/// UDP keep-alive like ScanSnap Home: an `ssNR` probe with sequence 1 and flag 0x1000 to port
/// 52217 every half second while a session is open.
final class Heartbeat: @unchecked Sendable {
    private let socket: UDPSocket
    private let timer: DispatchSourceTimer
    private let queue: DispatchQueue

    init(scannerIP: String, hostIP: Bytes, hostMAC: Bytes) throws {
        // ScanSnap Home sends from 55264; any port works if that one is taken.
        let socket = try (try? UDPSocket(port: 55264)) ?? UDPSocket()
        let packet = Discovery.probe(tag: "ssNR", flag: Discovery.heartbeatFlag, hostIP: hostIP, hostMAC: hostMAC,
                                     replyPort: socket.port, sequence: 1)
        let queue = DispatchQueue(label: "Scandal.heartbeat")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.5)
        timer.setEventHandler {
            socket.send(packet, to: scannerIP, port: Discovery.port)
            // Drain the (unreliable) replies.
            while (try? socket.receive(timeout: 0)) != nil {}
        }
        self.socket = socket
        self.queue = queue
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer.cancel()
        queue.sync {}
        socket.close()
    }
}

/// Listens for the touch panel's "Scan" button. Pressing it sends a 48-byte datagram
/// (`u32 0x30 | "ssNR" | u32 1 | u32 0 | u8 counter …`) three times to the registered host port.
final class ScanButtonListener: @unchecked Sendable {
    static let port: UInt16 = 55265

    private let socket: UDPSocket
    private let thread: Thread
    private let stopped: Atomic<Bool>

    init(scannerIP: String, onPress: @escaping @Sendable () -> Void) throws {
        let socket = try UDPSocket(port: Self.port)
        let stopped = Atomic(false)
        let thread = Thread {
            var lastCounter: UInt8?
            var lastPress = Date.distantPast
            while !stopped.value {
                guard let packet = try? socket.receive(timeout: 0.5) else {
                    if stopped.value { return }
                    continue
                }
                let data = packet.data
                guard packet.from == scannerIP, data.count >= 17, data.slice(4..<8) == Wire.magic,
                      data.u32BE(at: 8) == 1 // 0x10 and 0x11 arrive on this port too and are not presses
                else { continue }
                let counter = data[16]
                // Each press is repeated three times with the same counter, about 0.5 s apart.
                if counter == lastCounter, Date().timeIntervalSince(lastPress) < 5 { continue }
                lastCounter = counter
                lastPress = Date()
                onPress()
            }
        }
        thread.name = "Scandal.scanButton"
        self.socket = socket
        self.stopped = stopped
        self.thread = thread
        thread.start()
    }

    func stop() {
        stopped.value = true
        socket.close()
    }
}

/// A tiny lock-protected value box.
final class Atomic<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    var value: Value {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }

    func mutate(_ change: (inout Value) -> Void) {
        lock.withLock { change(&storage) }
    }
}
