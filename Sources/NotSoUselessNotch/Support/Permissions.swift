import AppKit
import CoreLocation
import EventKit

/// The optional permissions, for the welcome tour and Settings: where each stands, and asking.
/// Nothing here is required: music, lyrics, the lock screen and the tray work without any of them.
final class Permissions: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Status {
        case notAsked, granted, denied

        var label: String {
            switch self {
            case .notAsked: return "Not set"
            case .granted: return "Allowed"
            case .denied: return "Off"
            }
        }
    }

    @Published private(set) var location: Status = .notAsked
    @Published private(set) var calendar: Status = .notAsked

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        refresh()
    }

    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined: location = .notAsked
        case .denied, .restricted: location = .denied
        default: location = .granted
        }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: calendar = .notAsked
        case .fullAccess: calendar = .granted
        default: calendar = .denied
        }
    }

    /// Asks the first time; after a "no", only System Settings can change it.
    func requestLocation() {
        if location == .notAsked {
            NSApp.activate(ignoringOtherApps: true)
            manager.requestWhenInUseAuthorization()
        } else {
            Self.openPrivacy("Privacy_LocationServices")
        }
    }

    func requestCalendar() {
        guard calendar == .notAsked else {
            Self.openPrivacy("Privacy_Calendars")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        EKEventStore().requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        refresh()
    }

    static func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
