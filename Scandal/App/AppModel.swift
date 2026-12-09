import Foundation
import Network
import Observation
#if os(macOS)
import SystemConfiguration
#endif
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
@Observable
final class AppModel {
    enum Connection: Equatable {
        case connecting
        /// Paired, but another computer is selected on the scanner's touch panel.
        case waitingForSelection
        case ready
        case unavailable(String)
    }

    enum SetupState: Equatable {
        case idle
        case pairing(ScannerInfo)
        case failed(String)
    }

    /// The configured scanner; nil until setup is done.
    private(set) var scanner: ScannerInfo?
    private(set) var connection: Connection = .connecting
    private(set) var setupState: SetupState = .idle
    /// From the scanner's status; nil while unknown.
    private(set) var feederEmpty: Bool?
    private(set) var isScanning = false
    private(set) var isStopping = false
    private(set) var isPreparingPDF = false

    let document: ScanDocument
    /// Its name is what the scanner shows, chosen on the first screen and in Settings.
    private(set) var identity: HostIdentity
    /// Whether the first screen, which asks for this device's name, comes before setup.
    private(set) var needsName: Bool
    /// While a new name is being sent to the scanner.
    private(set) var isRenaming = false

    var alert: AlertMessage?
    /// fileExporter state.
    var isExporting = false
    private(set) var exportFile: PDFFile?
    /// A short confirmation after saving.
    private(set) var savedConfirmation: SavedConfirmation?

    struct AlertMessage: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var message: String
    }

    struct SavedConfirmation: Equatable {
        let id = UUID()
        var fileName: String
        var url: URL?
    }

    @ObservationIgnored private var device: ScanSnapDevice?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var isSuspended = false
    /// Debug screenshots with a made-up scanner (see `ReviewDemo`): never connects.
    @ObservationIgnored private var isDemo = false
    /// A new name that couldn't be sent is tried again once per launch, not on every reconnection.
    @ObservationIgnored private var triedSendingName = false
    /// Whether the autoplaying demo has picked the scanner.
    @ObservationIgnored private var demoStarted = false
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var lastPathWasSatisfied = true
    /// Discovery sweeps in flight, each with the flag that stops it early.
    @ObservationIgnored private var searches: [UUID: (task: Task<[ScannerInfo], Never>, stop: Atomic<Bool>)] = [:]

    /// For the macOS app delegate, which releases the scanner on quit.
    static private(set) weak var current: AppModel?

    init() {
        #if os(iOS)
        Self.deviceKind = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        if let stored = Preferences.identity {
            identity = stored
        } else {
            let fresh = HostIdentity.generate(name: Self.deviceDisplayName)
            Preferences.identity = fresh
            identity = fresh
        }
        scanner = Preferences.scanner
        needsName = !Preferences.hasChosenName
        document = ScanDocument()
        // Set up before names could change: the scanner already has this one.
        if scanner != nil, Preferences.nameOnScanner == nil {
            Preferences.nameOnScanner = identity.name
        }
        // The first versions named every device "Scandal on iPhone" (or iPad, or Mac). Use the
        // suggested name instead; a paired scanner gets it on the next connection.
        if identity.name.hasPrefix("Scandal on ") {
            identity.name = String(Self.deviceDisplayName.prefix(30))
            Preferences.identity = identity
        }
        Self.current = self

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(satisfied: satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "Scandal.network"))

        #if DEBUG
        if let demo = ReviewDemo.current {
            isDemo = true
            identity.name = ReviewDemo.deviceName
            switch demo {
            case .setup:
                needsName = true
            case .found:
                needsName = false
            case .pick:
                scanner = ReviewDemo.scanner
                connection = .waitingForSelection
            case .settings, .statusLabels, .ready:
                scanner = ReviewDemo.scanner
                connection = .ready
            case .pages, .preview, .scanning:
                scanner = ReviewDemo.scanner
                connection = .ready
                let pages = ReviewDemoPages.make()
                for image in demo == .scanning ? Array(pages.prefix(5)) : pages {
                    document.append(ScannedPage(image: image, skipped: false))
                }
                isScanning = demo == .scanning
            }
            return
        }
        #endif
        if scanner != nil { connect() }
    }

    /// The suggested name for this device: its own name, such as "John’s iPhone". iOS only reveals
    /// it to apps with the user-assigned-device-name entitlement and otherwise answers with just
    /// the model ("iPhone"), which people can change on the first screen and in Settings.
    static var deviceDisplayName: String {
        #if os(macOS)
        let name = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? Host.current().localizedName
        #else
        let name: String? = UIDevice.current.name
        #endif
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            #if os(macOS)
            return "Mac"
            #else
            return UIDevice.current.model
            #endif
        }
        return name
    }

    /// "Mac", "iPhone" or "iPad", for text that names this device. Set once at launch, so that
    /// text made outside the main actor, such as error messages, can use it too.
    nonisolated(unsafe) private(set) static var deviceKind = "Mac"

    var deviceKind: String { Self.deviceKind }

    var canScan: Bool {
        connection == .ready && !isScanning
    }

    // MARK: Connection

    func connect() {
        guard let scanner, !isSuspended, !isDemo else { return }
        connectTask?.cancel()
        if case .unavailable = connection { connection = .connecting }
        connectTask = Task { [weak self] in
            var failures = 0
            var ip = scanner.ip
            while !Task.isCancelled {
                guard let self else { return }
                let device = self.makeDevice(ip: ip)
                do {
                    try await device.connect()
                    guard !Task.isCancelled else {
                        await device.disconnect()
                        return
                    }
                    self.device = device
                    self.connection = .ready
                    self.sendNameIfChanged()
                    return
                } catch ScanSnapError.notSelected {
                    self.connection = .waitingForSelection
                    try? await Task.sleep(for: .seconds(3))
                } catch {
                    failures += 1
                    if failures >= 2 {
                        self.connection = .unavailable((error as? ScanSnapError ?? .connectionLost).localizedDescription)
                    }
                    // The scanner may have a new address: look for it by serial number.
                    if failures.isMultiple(of: 2), let found = await self.rediscover(scanner), found.ip != ip {
                        ip = found.ip
                        self.updateScanner(found)
                        continue
                    }
                    try? await Task.sleep(for: .seconds(min(30, 2 << min(failures, 4))))
                }
            }
        }
    }

    func retry() {
        connection = .connecting
        connect()
    }

    private func makeDevice(ip: String) -> ScanSnapDevice {
        ScanSnapDevice(scannerIP: ip, identity: identity) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    private func handle(_ event: ScanSnapDevice.Event) {
        switch event {
        case .status(let status):
            feederEmpty = status.feederEmpty
        case .scanButtonPressed:
            scan()
        case .disconnected:
            device = nil
            feederEmpty = nil
            connection = .connecting
            connect()
        }
    }

    private func rediscover(_ scanner: ScannerInfo) async -> ScannerInfo? {
        let mac = identity.mac
        let found = await Task.detached { Discovery.search(hostMAC: mac) }.value
        return found.first { $0.id == scanner.id }
    }

    private func updateScanner(_ info: ScannerInfo) {
        scanner = info
        Preferences.scanner = info
    }

    private func networkChanged(satisfied: Bool) {
        defer { lastPathWasSatisfied = satisfied }
        guard satisfied, !lastPathWasSatisfied, device == nil, scanner != nil else { return }
        connect()
    }

    /// iOS: the app went to the background. Release the scanner so other devices can use it.
    func suspend() {
        guard !isSuspended, !isScanning else { return }
        isSuspended = true
        connectTask?.cancel()
        if let device {
            self.device = nil
            Task { await device.disconnect() }
        }
        connection = .connecting
        feederEmpty = nil
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        connect()
    }

    /// macOS: the app is quitting.
    func releaseScannerBeforeQuitting() {
        connectTask?.cancel()
        device?.disconnectBlocking()
        device = nil
    }

    // MARK: Setup

    /// Sweeps the local networks for scanners. Stops early when the calling task is cancelled.
    func searchForScanners() async -> [ScannerInfo] {
        if case .pairing = setupState { return [] }
        #if DEBUG
        if isDemo {
            try? await Task.sleep(for: .seconds(1.5))
            if ReviewDemo.autoplay, !demoStarted {
                demoStarted = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    await setUp(ReviewDemo.scanner)
                }
            }
            return [ReviewDemo.scanner]
        }
        #endif
        let mac = identity.mac
        let stop = Atomic(false)
        let task = Task.detached { Discovery.search(hostMAC: mac, shouldStop: { stop.value }) }
        let id = UUID()
        searches[id] = (task, stop)
        defer { searches[id] = nil }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            stop.value = true
        }
    }

    /// Stops every discovery sweep and waits until none is sending probes anymore.
    private func stopSearching() async {
        let running = Array(searches.values)
        for search in running { search.stop.value = true }
        for search in running { _ = await search.task.value }
    }

    func lookUpScanner(at ip: String) async -> ScannerInfo {
        let mac = identity.mac
        let info = await Task.detached { Discovery.probe(ip: ip, hostMAC: mac) }.value
        return info ?? ScannerInfo(ip: ip, name: "", model: "ScanSnap", serial: "", mac: "")
    }

    /// Adds this device to the scanner, then connects (which waits until it's picked on the panel).
    func setUp(_ info: ScannerInfo) async {
        if case .pairing = setupState { return }
        setupState = .pairing(info)
        #if DEBUG
        if isDemo {
            // Pretend to add this device, then wait on the scanner, then be picked.
            try? await Task.sleep(for: .seconds(3))
            setupState = .idle
            scanner = info
            connection = .waitingForSelection
            try? await Task.sleep(for: .seconds(ReviewDemo.pickSeconds))
            if scanner == info { connection = .ready }
            return
        }
        #endif
        // The scanner drops a session that is being set up when it receives discovery probes from
        // the same host, so the setup screen's search must be over before pairing starts.
        await stopSearching()
        let device = makeDevice(ip: info.ip)
        var attempt = 1
        while true {
            Log.info("Adding this device to \(info.model) \(info.name) at \(info.ip) (attempt \(attempt))")
            do {
                try await device.pair()
                Log.info("Added")
                break
            } catch let error as ScanSnapError where attempt < 2 && (error == .connectionLost || error == .timeout) {
                // Pairing starts from scratch each time, so a dropped connection is worth one retry.
                Log.info("Failed: \(error); trying again")
                attempt += 1
                try? await Task.sleep(for: .seconds(1))
            } catch {
                Log.info("Failed: \(error)")
                setupState = .failed((error as? ScanSnapError ?? .connectionLost).localizedDescription)
                return
            }
        }
        setupState = .idle
        Preferences.nameOnScanner = identity.name
        updateScanner(info)
        connection = .connecting
        connect()
    }

    // MARK: Name

    /// The scanner refuses names longer than 30 characters; an empty name falls back to the
    /// suggested one.
    private func cleaned(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? Self.deviceDisplayName : trimmed).prefix(30))
    }

    /// From the first screen.
    func chooseName(_ name: String) {
        identity.name = cleaned(name)
        needsName = false
        guard !isDemo else { return }
        Preferences.identity = identity
        Preferences.hasChosenName = true
    }

    /// From the setup screen: back to the name step, until a scanner is being added.
    func editName() {
        if case .pairing = setupState { return }
        needsName = true
    }

    /// From Settings: keeps the new name, and sends it to the scanner.
    func rename(to name: String) {
        let name = cleaned(name)
        guard name != identity.name else { return }
        identity.name = name
        #if DEBUG
        if isDemo {
            isRenaming = true
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                isRenaming = false
            }
            return
        }
        #endif
        Preferences.identity = identity
        triedSendingName = false
        sendNameIfChanged()
    }

    /// The scanner only takes a new name while adding a device, so this adds it again (which
    /// keeps its profile and its place on the touch panel), then reconnects. If that fails, it's
    /// tried again on the next launch, or after the next rename.
    private func sendNameIfChanged() {
        guard let scanner, !isDemo, !isScanning, !isRenaming, !triedSendingName,
              identity.name != Preferences.nameOnScanner else { return }
        triedSendingName = true
        isRenaming = true
        connectTask?.cancel()
        let previous = device
        device = nil
        connection = .connecting
        let name = identity.name
        connectTask = Task { [weak self] in
            await previous?.disconnect()
            guard let self else { return }
            let pairing = self.makeDevice(ip: scanner.ip)
            do {
                Log.info("Sending the new name to the scanner")
                try await pairing.pair()
                Preferences.nameOnScanner = name
            } catch {
                Log.info("Couldn’t send the new name: \(error)")
            }
            self.isRenaming = false
            guard !Task.isCancelled else { return }
            self.connect()
        }
    }

    func forgetScanner() {
        connectTask?.cancel()
        if let device {
            Task { await device.disconnect() }
        }
        device = nil
        scanner = nil
        if !isDemo { Preferences.scanner = nil }
        connection = .connecting
        feederEmpty = nil
        setupState = .idle
    }

    // MARK: Diagnostics

    /// A text report of everything the scanner says about itself, for finding details Scandal
    /// doesn't decode yet (such as the scanner's color).
    func scannerDiagnostics() async -> String {
        let scanner = self.scanner
        let mac = identity.mac
        let discoveryReply = await Task.detached { () -> Bytes? in
            guard let scanner else { return nil }
            return Discovery.probeReply(ip: scanner.ip, hostMAC: mac)?.data
        }.value
        var session: ScannerDiagnostics?
        if let device {
            session = try? await device.diagnostics()
        }
        let report = DiagnosticsReport.make(scanner: scanner, discoveryReply: discoveryReply, session: session,
                                            appVersion: Self.appVersion)
        return report + "\n\nLog\n\n" + Log.transcript
    }

    /// The log of what was said to the scanner, with enough context to make sense of it.
    var transcript: String {
        """
        Scandal \(Self.appVersion), \(Self.deviceDisplayName)
        Host ID \(identity.hostID), MAC \(identity.mac.hex)
        Scanner: \(scanner.map { "\($0.model) \($0.name) at \($0.ip)" } ?? "none yet")

        \(Log.transcript)
        """
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Scanning

    func scan() {
        guard let device, canScan else { return }
        isScanning = true
        isStopping = false
        let settings = Preferences.scanSettings
        let skipBlank = Preferences.skipsBlankPages
        let recognizeText = Preferences.recognizesText
        let grayscale = settings.colorMode == .gray

        let (sheets, continuation) = AsyncStream.makeStream(of: RawSheet.self)
        // Pages are processed in order while the scanner keeps feeding.
        let processing = Task { [document] in
            for await sheet in sheets {
                for jpeg in [sheet.front, sheet.back] {
                    guard let processed = await Task.detached(priority: .userInitiated, operation: {
                        PageProcessor.process(jpeg, dpi: sheet.dpi, grayscale: grayscale)
                    }).value else { continue }
                    // Both sides are always scanned; blank ones (usually backs) are skipped.
                    let page = ScannedPage(image: processed, skipped: skipBlank && processed.isBlank)
                    document.append(page)
                    if recognizeText, !page.isSkipped { page.startTextRecognition() }
                }
            }
        }

        Task {
            do {
                _ = try await device.scan(settings: settings) { _ = continuation.yield($0) }
            } catch let error as ScanSnapError {
                report(error)
            } catch {
                report(.connectionLost)
            }
            continuation.finish()
            await processing.value
            isScanning = false
            isStopping = false
        }
    }

    func stopScanning() {
        guard isScanning else { return }
        isStopping = true
        device?.stopScanning()
    }

    private func report(_ error: ScanSnapError) {
        switch error {
        case .noPaper:
            alert = AlertMessage(title: "No Paper", message: "Put your document in the scanner’s feeder, then try again.")
        case .paperJam, .doubleFeed, .coverOpen, .feedError:
            alert = AlertMessage(title: "Scanning Stopped", message: error.localizedDescription)
        default:
            alert = AlertMessage(title: "Scan Failed", message: error.localizedDescription)
        }
    }

    // MARK: Saving

    func save() {
        guard !document.includedPages.isEmpty, !isPreparingPDF else { return }
        isPreparingPDF = true
        Task {
            let data = await document.makePDF(recognizeText: Preferences.recognizesText)
            exportFile = PDFFile(data: data)
            isPreparingPDF = false
            isExporting = true
        }
    }

    func exportFinished(_ result: Result<URL, Error>) {
        exportFile = nil
        switch result {
        case .success(let url):
            savedConfirmation = SavedConfirmation(fileName: url.lastPathComponent, url: url)
            document.clear()
            let id = savedConfirmation?.id
            Task {
                try? await Task.sleep(for: .seconds(4))
                if savedConfirmation?.id == id { savedConfirmation = nil }
            }
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                alert = AlertMessage(title: "Couldn’t Save", message: error.localizedDescription)
            }
        }
    }

    func dismissSavedConfirmation() {
        savedConfirmation = nil
    }

    func discard() {
        document.clear()
    }

    /// For sharing: builds the PDF on demand.
    var shareablePDF: ShareablePDF {
        let document = document
        return ShareablePDF(title: document.title) {
            await document.makePDF(recognizeText: Preferences.recognizesText)
        }
    }
}
