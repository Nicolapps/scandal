import Foundation

/// A session with one scanner, modeled on how ScanSnap Home behaves:
///
/// - **Connect**: scan channel A (INQUIRY, VPD f0, E7, C2 polling), control channel
///   0x13 → 0x0100 → 0x0210 → 0x11 (flag 0), then a fresh scan channel B that keeps polling C2
///   every 250 ms, a UDP heartbeat, and 0x0210 every 10 s.
/// - **Pair** (first time only): the same with 0x11 flag 5, then add ourselves as a user with a
///   profile (0x0110), then leave the pairing state. The user then picks this device on the
///   scanner's touch panel.
/// - **Scan**: 0x0100 → 0x0610 (select profile) → stop polling → D5 … D6 → resume polling.
///
/// All blocking work runs on one serial queue; the async methods hop onto it.
final class ScanSnapDevice: @unchecked Sendable {
    enum Event: Sendable {
        case status(HardwareStatus)
        case scanButtonPressed
        case disconnected(ScanSnapError)
    }

    let scannerIP: String
    let identity: HostIdentity

    private let io = DispatchQueue(label: "Scandal.device")
    private let onEvent: @Sendable (Event) -> Void
    private var channel: ScsiChannel?
    private var heartbeat: Heartbeat?
    private var buttonListener: ScanButtonListener?
    private var announcer: DispatchSourceTimer?
    private var hostIP: Bytes = []
    private var generation = 0
    private let stopRequested = Atomic(false)
    private let lastStatus = Atomic<HardwareStatus?>(nil)
    private var identification: ScsiChannel.Identification?
    /// Set once 0x11 with flag 5 may have been sent, until `finishPairing` has run.
    private var isInPairingState = false

    private var control: ControlChannel { ControlChannel(scannerIP: scannerIP, identity: identity) }

    init(scannerIP: String, identity: HostIdentity, onEvent: @escaping @Sendable (Event) -> Void) {
        self.scannerIP = scannerIP
        self.identity = identity
        self.onEvent = onEvent
    }

    // MARK: Public API

    func connect() async throws {
        try await perform { try self.openSession(pairing: false) }
    }

    /// Adds this device to the scanner. Afterwards it must be selected on the touch panel before
    /// `connect()` succeeds (until then it throws `.notSelected`).
    func pair() async throws {
        try await perform { try self.runPairing() }
    }

    /// Scans every sheet in the feeder. `onSheet` is called on a background queue.
    func scan(settings: ScanSettings, onSheet: @escaping @Sendable (RawSheet) -> Void) async throws -> Int {
        stopRequested.value = false
        return try await perform { try self.runScan(settings: settings, onSheet: onSheet) }
    }

    /// Finishes the current sheet, then stops.
    func stopScanning() {
        stopRequested.value = true
    }

    func disconnect() async {
        _ = try? await perform { self.teardown(unregister: true) }
    }

    /// What the scanner says about itself, for the diagnostics screen. Reads only.
    func diagnostics() async throws -> ScannerDiagnostics {
        try await perform { self.collectDiagnostics() }
    }

    /// For app termination: releases the scanner, waiting at most a moment.
    func disconnectBlocking(timeout: TimeInterval = 1.5) {
        let done = DispatchSemaphore(value: 0)
        io.async {
            self.teardown(unregister: true)
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
    }

    // MARK: Internals (on `io`)

    private func perform<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            io.async {
                do {
                    continuation.resume(returning: try work())
                } catch let error as ScanSnapError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: ScanSnapError.protocolError(error.localizedDescription))
                }
            }
        }
    }

    private func collectDiagnostics() -> ScannerDiagnostics {
        var usersJSON: String?
        if var users = try? control.users() {
            // Profiles are long and not about the scanner itself.
            if let profiles = users["profiles"] as? [Any] {
                users["profiles"] = "\(profiles.count) profiles (omitted)"
            }
            if let data = try? JSONSerialization.data(withJSONObject: users, options: [.prettyPrinted, .sortedKeys]) {
                usersJSON = String(decoding: data, as: UTF8.self)
            }
        }
        return ScannerDiagnostics(identification: identification, deviceInfo: try? control.deviceInfo(), usersJSON: usersJSON)
    }

    private func openSession(pairing: Bool) throws {
        teardown(unregister: false)

        Log.info("Opening the first scan channel")
        let first = try ScsiChannel(scannerIP: scannerIP, mac: identity.mac)
        defer { first.close() }
        identification = try first.initialize()
        first.startPolling(onStatus: { _ in }, onFailure: { _ in })
        hostIP = first.localAddress
        Log.info("Connecting from \(IPv4.string(hostIP)) (pairing: \(pairing))")
        if pairing {
            // From here on the scanner may be in the pairing state, which `runPairing` must leave.
            isInPairingState = true
            try control.beginPairing(hostIP: hostIP)
        } else {
            try control.connect(hostIP: hostIP)
        }
        first.stopPolling()
        first.close()

        // ScanSnap Home reconnects the scan channel after registering.
        Thread.sleep(forTimeInterval: 0.2)
        Log.info("Opening the second scan channel")
        let channel = try ScsiChannel(scannerIP: scannerIP, mac: identity.mac)
        do {
            let status = try channel.hardwareStatus()
            lastStatus.value = status
            onEvent(.status(status))
        } catch {
            channel.close()
            throw error
        }
        self.channel = channel
        generation += 1
        startPolling(channel)
        heartbeat = try? Heartbeat(scannerIP: scannerIP, hostIP: hostIP, hostMAC: identity.mac)

        if !pairing {
            startAnnouncer()
            let onEvent = onEvent
            buttonListener = try? ScanButtonListener(scannerIP: scannerIP) {
                onEvent(.scanButtonPressed)
            }
            if buttonListener == nil {
                Log.info("Scan button unavailable: UDP \(ScanButtonListener.port) is in use (ScanSnap Home running?)")
            }
        }
        Thread.sleep(forTimeInterval: 1.0)
    }

    private func startPolling(_ channel: ScsiChannel) {
        let generation = generation
        let lastStatus = lastStatus
        let onEvent = onEvent
        channel.startPolling(
            onStatus: { status in
                if lastStatus.value != status {
                    lastStatus.value = status
                    onEvent(.status(status))
                }
            },
            onFailure: { [weak self] error in
                self?.io.async {
                    guard let self, self.generation == generation else { return }
                    Log.info("Lost connection: \(error)")
                    self.teardown(unregister: false)
                    onEvent(.disconnected(error as? ScanSnapError ?? .connectionLost))
                }
            }
        )
    }

    private func startAnnouncer() {
        let timer = DispatchSource.makeTimerSource(queue: io)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [weak self] in
            guard let self, !self.hostIP.isEmpty else { return }
            try? self.control.announce(hostIP: self.hostIP)
        }
        announcer = timer
        timer.resume()
    }

    private func teardown(unregister: Bool) {
        generation += 1
        announcer?.cancel()
        announcer = nil
        buttonListener?.stop()
        buttonListener = nil
        heartbeat?.stop()
        heartbeat = nil
        let hadSession = channel != nil
        channel?.close()
        channel = nil
        lastStatus.value = nil
        if unregister, hadSession, !hostIP.isEmpty {
            control.unregister()
        }
    }

    private func runPairing() throws {
        isInPairingState = false
        defer {
            // Always leave the pairing state, also when the session failed after entering it
            // (e.g. while opening the second scan channel): otherwise the touch panel stays on
            // "Processing" and the scanner refuses to connect until it's turned off.
            if isInPairingState {
                Log.info("Leaving the pairing state")
                control.finishPairing(hostIP: hostIP)
                isInPairingState = false
            }
            teardown(unregister: false)
        }
        try openSession(pairing: true)
        Log.info("Adding this device as a user with a profile")
        try control.claim(hostIP: hostIP)
    }

    private func runScan(settings: ScanSettings, onSheet: @escaping @Sendable (RawSheet) -> Void) throws -> Int {
        if channel == nil {
            try openSession(pairing: false)
        }

        // The scanner occasionally loses profiles; add ours again if it's missing.
        var profile = try control.scanProfile(hostIP: hostIP)
        if profile?.isOwn != true {
            Log.info("No profile of our own on the scanner; adding it")
            try runPairing()
            try openSession(pairing: false)
            profile = try control.scanProfile(hostIP: hostIP)
        }
        guard let selected = profile, let channel else { throw ScanSnapError.rejected("the scan", 0) }
        try control.selectProfile(selected.id)

        channel.stopPolling()
        do {
            let job = ScanJob(channel: channel, settings: settings)
            let sheets = try job.run(onSheet: onSheet, shouldStop: { stopRequested.value })
            startPolling(channel)
            return sheets
        } catch let error as ScanSnapError {
            switch error {
            case .connectionLost, .timeout, .connectionFailed:
                teardown(unregister: false)
                onEvent(.disconnected(error))
            default:
                startPolling(channel)
            }
            throw error
        }
    }
}
