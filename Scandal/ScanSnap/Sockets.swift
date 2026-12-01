import Darwin
import Foundation

/// Minimal blocking BSD sockets. The scanner protocol is strictly request/response, so plain
/// blocking I/O on our own serial queues is the simplest thing that works.
final class TCPSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32
    /// "host:port", for the log.
    private let peer: String

    init(host: String, port: UInt16, connectTimeout: TimeInterval = 5, ioTimeout: TimeInterval = 30) throws {
        peer = "\(host):\(port)"
        var address = try SocketAddress.make(host: host, port: port)
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard sock >= 0 else { throw ScanSnapError.connectionFailed(String(cString: strerror(errno))) }

        var on: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))

        // Non-blocking connect so that an absent scanner fails fast.
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else {
                let message = String(cString: strerror(errno))
                Log.info("\(host):\(port): connect failed: \(message)")
                Darwin.close(sock)
                throw ScanSnapError.connectionFailed(message)
            }
            var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&pfd, 1, Int32(connectTimeout * 1000))
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(sock, SOL_SOCKET, SO_ERROR, &error, &length)
            guard ready > 0, error == 0 else {
                Log.info("\(host):\(port): connect failed: \(ready == 0 ? "timed out" : String(cString: strerror(error)))")
                Darwin.close(sock)
                throw ready == 0 ? ScanSnapError.timeout : ScanSnapError.connectionFailed(String(cString: strerror(error)))
            }
        }
        _ = fcntl(sock, F_SETFL, flags & ~O_NONBLOCK)
        fd = sock
        setTimeout(ioTimeout)
    }

    deinit {
        close()
    }

    func setTimeout(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - floor(seconds)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    func send(_ bytes: Bytes) throws {
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { buffer in
                Darwin.send(fd, buffer.baseAddress! + sent, bytes.count - sent, 0)
            }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                Log.info("\(peer): send failed after \(sent)/\(bytes.count) bytes: \(String(cString: strerror(code)))")
                throw (code == EAGAIN || code == EWOULDBLOCK) ? ScanSnapError.timeout : ScanSnapError.connectionLost
            }
            sent += n
        }
    }

    func receive(exactly count: Int) throws -> Bytes {
        var buffer = Bytes(zeros: count)
        var received = 0
        while received < count {
            let n = buffer.withUnsafeMutableBytes { raw in
                Darwin.recv(fd, raw.baseAddress! + received, count - received, 0)
            }
            if n == 0 {
                Log.info("\(peer): connection closed after \(received)/\(count) bytes")
                throw ScanSnapError.connectionLost
            }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                Log.info("\(peer): receive failed after \(received)/\(count) bytes: \(String(cString: strerror(code)))")
                throw (code == EAGAIN || code == EWOULDBLOCK) ? ScanSnapError.timeout : ScanSnapError.connectionLost
            }
            received += n
        }
        return buffer
    }

    /// Our own IPv4 address on the interface that reaches the scanner.
    var localAddress: Bytes {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return withUnsafeBytes(of: address.sin_addr) { Bytes($0) }
    }

    /// Wakes up a call blocked in another thread; it then fails with `connectionLost`.
    func interrupt() {
        lock.lock()
        defer { lock.unlock() }
        if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR) }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }
}

final class UDPSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32
    let port: UInt16

    /// Binds to `port` on all interfaces (0 = any free port).
    init(port: UInt16 = 0, broadcast: Bool = false) throws {
        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { throw ScanSnapError.connectionFailed(String(cString: strerror(errno))) }
        var on: Int32 = 1
        if broadcast {
            setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: 0) // INADDR_ANY
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(sock)
            throw ScanSnapError.connectionFailed(message)
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(sock, $0, &length) }
        }
        fd = sock
        self.port = UInt16(bigEndian: bound.sin_port)
    }

    deinit {
        close()
    }

    /// Sends a datagram. Errors are reported but harmless for best-effort traffic (e.g. a broadcast
    /// that the platform does not allow).
    @discardableResult
    func send(_ bytes: Bytes, to host: String, port: UInt16) -> Bool {
        guard var address = try? SocketAddress.make(host: host, port: port) else { return false }
        let n = bytes.withUnsafeBytes { buffer in
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.sendto(fd, buffer.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return n == bytes.count
    }

    /// Waits up to `timeout` for a datagram. Returns nil on timeout.
    func receive(timeout: TimeInterval) throws -> (data: Bytes, from: String)? {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&pfd, 1, Int32(max(timeout, 0) * 1000))
        if ready < 0 {
            if errno == EINTR { return nil }
            throw ScanSnapError.connectionLost
        }
        if ready == 0 { return nil }
        guard pfd.revents & Int16(POLLIN) != 0 else { throw ScanSnapError.connectionLost }

        var buffer = Bytes(zeros: 2048)
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = buffer.withUnsafeMutableBytes { raw in
            withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(fd, raw.baseAddress, raw.count, 0, $0, &length)
                }
            }
        }
        if n < 0 { throw ScanSnapError.connectionLost }
        let from = withUnsafeBytes(of: address.sin_addr) { IPv4.string(Bytes($0)) }
        return (Bytes(buffer[0..<n]), from)
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }
}

private enum SocketAddress {
    static func make(host: String, port: UInt16) throws -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
            throw ScanSnapError.connectionFailed("Invalid IP address \(host)")
        }
        return address
    }
}

/// The IPv4 networks this device is on, used to sweep for scanners.
struct LocalNetwork: Hashable {
    var interface: String
    var address: UInt32
    var netmask: UInt32

    var broadcast: UInt32 { address | ~netmask }

    /// Host addresses in the subnet. Large networks are narrowed to the surrounding /24.
    var hosts: [UInt32] {
        var mask = netmask
        if mask.nonzeroBitCount < 22 { mask = 0xFFFF_FF00 }
        let network = address & mask
        let size = ~mask
        guard size >= 2 else { return [] }
        return (1..<size).map { network | $0 }.filter { $0 != address }
    }

    static func current() -> [LocalNetwork] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }

        var networks: [LocalNetwork] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(truncatingIfNeeded: entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = entry.pointee.ifa_netmask
            else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            // Skip cellular, VPN and peer-to-peer interfaces: the scanner is on the Wi-Fi/Ethernet LAN.
            let skipped = ["pdp_ip", "utun", "ipsec", "awdl", "llw", "bridge", "ap", "anpi", "gif", "stf"]
            guard !skipped.contains(where: { name.hasPrefix($0) }) else { continue }
            let address = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            // Link-local (169.254/16) means there is no real network.
            guard address >> 16 != 0xA9FE else { continue }
            networks.append(LocalNetwork(interface: name, address: address, netmask: netmask))
        }
        return networks.sorted { $0.interface < $1.interface }
    }
}
