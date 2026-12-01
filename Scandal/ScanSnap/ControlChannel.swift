import Foundation

/// How this device identifies itself to the scanner. Generated once and kept forever, so that the
/// scanner keeps recognizing us (it lists us by `name` on its touch panel).
struct HostIdentity: Codable, Hashable, Sendable {
    /// Shown on the scanner's touch panel. The scanner refuses names longer than 30 characters.
    var name: String
    /// 16 lowercase hex characters (8 bytes). Appears in discovery replies and in the C2 status.
    var hostID: String
    /// 32 uppercase hex characters. Owner of the profile we create on the scanner.
    var userID: String
    /// 6 bytes. Any stable, locally administered address works.
    var mac: Bytes

    static let notificationPort: UInt16 = 55265

    var hostIDBytes: Bytes { Bytes(hex: hostID) ?? Bytes(zeros: 8) }

    static func generate(name: String) -> HostIdentity {
        var mac = (0..<6).map { _ in UInt8.random(in: 0...255) }
        mac[0] = (mac[0] | 0x02) & 0xFE // locally administered, unicast
        return HostIdentity(
            name: String(name.prefix(30)),
            hostID: (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined(),
            userID: UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased(),
            mac: mac
        )
    }
}

/// Control channel (TCP 53219). One TCP connection per command: read the greeting, send the frame,
/// read the reply.
///
/// | Command | Meaning |
/// |---|---|
/// | 0x11 | register host (flag 5 = pair, 0 = connect) |
/// | 0x12 | unregister |
/// | 0x13 | device name |
/// | 0x30 | state |
/// | 0x41 | JSON call (users, profiles, announce, profile selection) |
struct ControlChannel: Sendable {
    static let port: UInt16 = 53219

    enum Sub: UInt16 {
        case getUsers = 0x0100
        case setProfiles = 0x0110
        case announce = 0x0210
        case selectProfile = 0x0610
    }

    let scannerIP: String
    let identity: HostIdentity
    var timeout: TimeInterval = 10

    private func call(_ command: UInt32, body: Bytes = [], extra: Bytes = [0, 0, 0, 0], timeout: TimeInterval? = nil) throws -> Bytes {
        let socket = try Wire.connect(to: scannerIP, port: Self.port, ioTimeout: timeout ?? self.timeout)
        defer { socket.close() }
        let frame = Wire.clientFrame(command: command, mac: identity.mac, body: body, extra: extra)
        Log.trace(String(format: "→ ctl %02x", command), frame.slice(0..<min(frame.count, 104)))
        try socket.send(frame)
        return try Wire.readFrame(from: socket, label: String(format: "ctl %02x", command))
    }

    /// Our IPv4 address as seen on the route to the scanner.
    func localAddress() throws -> Bytes {
        let socket = try TCPSocket(host: scannerIP, port: Self.port, ioTimeout: timeout)
        defer { socket.close() }
        return socket.localAddress
    }

    // MARK: Simple commands

    func deviceName() throws -> String {
        try deviceInfo().cString(16..<80)
    }

    /// The whole 0x13 reply. Only the name is decoded; the rest is shown on the diagnostics screen.
    func deviceInfo() throws -> Bytes {
        try call(0x13)
    }

    /// Meaning unknown; replayed in the order ScanSnap Home uses it.
    @discardableResult
    func state() throws -> UInt32 {
        try call(0x30).u32BE(at: 16)
    }

    /// Unregister. Does not always answer, so failures are ignored.
    func unregister() {
        _ = try? call(0x12, extra: [0, 0, 0, 1], timeout: 2)
    }

    /// 0x11 registration. The 352-byte body:
    /// 0: `01 00 1e 00`, 4: u32 flag, 12: host IP, 18: u16 notification port,
    /// 68: u16 year, month, day, hour, minute, second, 0, 76: 8-byte host ID, 84: i32 time zone bias (s).
    func register(hostIP: Bytes, flag: UInt32, date: Date = Date()) throws {
        let reply = try call(0x11, body: Self.registrationBody(identity: identity, hostIP: hostIP, flag: flag, date: date))
        let status = Wire.status(of: reply)
        switch status {
        case 0xFFFF_FFF9: throw ScanSnapError.notSelected
        case 0xFFFF_FFFC: throw ScanSnapError.busy
        case let s where Wire.isError(s): throw ScanSnapError.rejected("the connection", s)
        default: break
        }
    }

    static func registrationBody(identity: HostIdentity, hostIP: Bytes, flag: UInt32, date: Date) -> Bytes {
        var body = Bytes(zeros: 352)
        body.put([0x01, 0x00, 0x1E, 0x00], at: 0)
        body.putU32BE(flag, at: 4)
        body.put(hostIP, at: 12)
        body.putU16BE(HostIdentity.notificationPort, at: 18)

        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents(in: .current, from: date)
        body.putU16BE(UInt16(c.year ?? 2026), at: 68)
        body[70] = UInt8(c.month ?? 1)
        body[71] = UInt8(c.day ?? 1)
        body[72] = UInt8(c.hour ?? 0)
        body[73] = UInt8(c.minute ?? 0)
        body[74] = UInt8(c.second ?? 0)
        body.put(identity.hostIDBytes, at: 76)
        let bias = Int32(-TimeZone.current.secondsFromGMT(for: date))
        body.putU32BE(UInt32(bitPattern: bias), at: 84)
        return body
    }

    // MARK: JSON calls

    /// Body: u32 BE length of the rest, u16 BE sub-command, 10 × 0, u32 LE JSON length, JSON.
    /// ScanSnap Home pretty-prints with two spaces and `" : "`, which is exactly what
    /// `JSONSerialization.prettyPrinted` produces.
    static func jsonBody(sub: UInt16, payload: Any?) throws -> Bytes {
        var json = Bytes()
        if let payload {
            json = Bytes(try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .withoutEscapingSlashes]))
        }
        var rest = Bytes()
        rest.appendU16BE(sub)
        rest += Bytes(zeros: 10)
        rest.appendU32LE(UInt32(json.count))
        rest += json
        var body = Bytes()
        body.appendU32BE(UInt32(rest.count))
        return body + rest
    }

    /// The reply repeats the body layout from offset 16. Without JSON it's an acknowledgement with
    /// a u32 status at offset 24 (0 = OK).
    @discardableResult
    func json(_ sub: Sub, _ payload: Any? = nil) throws -> Any? {
        let reply = try call(0x41, body: try Self.jsonBody(sub: sub.rawValue, payload: payload))
        let status = Wire.status(of: reply)
        guard !Wire.isError(status), reply.count >= 22 else {
            throw ScanSnapError.rejected(Self.describe(sub), status)
        }
        guard reply.u16BE(at: 20) == sub.rawValue else {
            throw ScanSnapError.protocolError("sub-command mismatch")
        }
        if reply.count >= 36 {
            let length = Int(reply.u32LE(at: 32))
            let raw = reply.slice(36..<(36 + length))
            if let first = raw.first(where: { $0 != 0x20 && $0 != 0x0A }), first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
                return try JSONSerialization.jsonObject(with: Data(raw))
            }
        }
        let ack = reply.u32BE(at: 24)
        if ack != 0 {
            throw ScanSnapError.rejected(Self.describe(sub), ack)
        }
        return nil
    }

    private static func describe(_ sub: Sub) -> String {
        switch sub {
        case .getUsers: "reading its profiles"
        case .setProfiles: "adding this device"
        case .announce: "the connection"
        case .selectProfile: "selecting the profile"
        }
    }

    func users() throws -> [String: Any] {
        (try json(.getUsers) as? [String: Any]) ?? [:]
    }

    func announce(hostIP: Bytes) throws {
        try json(.announce, [
            "host_address": IPv4.string(hostIP),
            "function_level": 2,
            "current_user_id": identity.userID,
            "host_port": Int(HostIdentity.notificationPort),
            "version": 1,
        ] as [String: Any])
    }

    func selectProfile(_ profileID: String) throws {
        try json(.selectProfile, ["version": 1, "prof_id": profileID] as [String: Any])
    }

    // MARK: Sequences

    /// Like ScanSnap Home starting up with an already paired scanner:
    /// 0x13 → 0x0100 → 0x0210 → 0x11 (flag 0).
    func connect(hostIP: Bytes) throws {
        _ = try deviceName()
        _ = try users()
        try announce(hostIP: hostIP)
        try register(hostIP: hostIP, flag: 0)
    }

    /// Like ScanSnap Home pairing: 0x13 → 0x0100 → 0x30 → 0x12 → 0x11 (flag 5) → 0x0210.
    func beginPairing(hostIP: Bytes) throws {
        _ = try deviceName()
        _ = try users()
        try state()
        unregister()
        try register(hostIP: hostIP, flag: 5)
        try announce(hostIP: hostIP)
    }

    /// Leaves the pairing state: 0x30 → 0x12 → 0x11 (flag 0). Must run even after errors, or the
    /// touch panel stays on "Processing" until the scanner is turned off. The final registration is
    /// refused until this device is selected on the panel, which is expected.
    func finishPairing(hostIP: Bytes) {
        _ = try? state()
        unregister()
        _ = try? register(hostIP: hostIP, flag: 0)
    }

    /// Adds this device as a user with its own profile. Only allowed in the pairing state.
    /// The list is replaced as a whole, so every other user and profile is sent back unchanged,
    /// and our own entry keeps its place (the scanner refuses a reordered list).
    func claim(hostIP: Bytes) throws {
        let current = try users()
        var connUser = current["conn_user"] as? [String: Any] ?? [:]
        let me: [String: Any] = [
            "name": String(identity.name.prefix(30)),
            "app_ver": 1,
            "prof_stat": 1,
            "scloud_user": "",
            "host_id": identity.hostID,
            "icon_id": 9,
            "color_id": 2,
        ]
        var userList = connUser["users"] as? [[String: Any]] ?? []
        if let index = userList.firstIndex(where: { $0["host_id"] as? String == identity.hostID }) {
            userList[index] = me
        } else {
            userList.append(me)
        }
        connUser["users"] = userList
        if connUser["select"] == nil {
            connUser["select"] = ["id": identity.hostID, "kind": 1] as [String: Any]
        }

        let profiles = current["profiles"] as? [[String: Any]] ?? []
        let previous = profiles.first { $0["user_id"] as? String == identity.userID }
        let others = profiles.filter { $0["user_id"] as? String != identity.userID }
        var own = ProfileTemplate.make()
        own["prof_id"] = previous?["prof_id"] as? String ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        own["user_name"] = String(identity.name.prefix(30))
        own["user_id"] = identity.userID
        own["color_id"] = 2
        own["host_address"] = IPv4.string(hostIP)
        own["disp_order"] = (others.compactMap { $0["disp_order"] as? Int }.max() ?? 0) + 1

        let payload: [String: Any] = [
            "conn_user": connUser,
            "version": current["version"] ?? 3,
            "profiles": others + [own],
        ]
        try json(.setProfiles, payload)
        try announce(hostIP: hostIP)
    }

    /// The profile to scan with: ours, else one for our address, else the first.
    func scanProfile(hostIP: Bytes) throws -> (id: String, isOwn: Bool)? {
        let profiles = try users()["profiles"] as? [[String: Any]] ?? []
        if let own = profiles.first(where: { $0["user_id"] as? String == identity.userID }),
           let id = own["prof_id"] as? String {
            return (id, true)
        }
        let fallback = profiles.first { $0["host_address"] as? String == IPv4.string(hostIP) } ?? profiles.first
        return (fallback?["prof_id"] as? String).map { ($0, false) }
    }
}
