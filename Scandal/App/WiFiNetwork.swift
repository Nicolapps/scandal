import Combine
import CoreLocation
import Foundation
#if os(iOS)
import NetworkExtension
#else
import CoreWLAN
#endif

/// The name of the Wi-Fi network this device is on, to help people put the scanner on the same
/// one. The system only reveals it to apps with location access, so Scandal asks for that only
/// when someone taps to see the name, and never uses the location itself.
@MainActor
final class WiFiNetwork: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum State: Equatable {
        /// Location access hasn't been asked for yet: the name can be shown on request.
        case canAsk
        case name(String)
        /// Access was refused, or there's no Wi-Fi network (or no name for it).
        case unavailable
    }

    @Published private(set) var state: State = .unavailable
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        update()
    }

    /// The network's name, when known.
    var name: String? {
        if case .name(let name) = state { name } else { nil }
    }

    /// Asks for location access; the name appears once it's granted.
    func requestName() {
        manager.requestWhenInUseAuthorization()
    }

    private func update() {
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .canAsk
        case .denied, .restricted:
            state = .unavailable
        default:
            Task { await readName() }
        }
    }

    private func readName() async {
        #if os(iOS)
        let name = await NEHotspotNetwork.fetchCurrent()?.ssid
        #else
        let name = CWWiFiClient.shared().interface()?.ssid()
        #endif
        if let name, !name.isEmpty {
            state = .name(name)
        } else {
            state = .unavailable
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.update() }
    }
}
