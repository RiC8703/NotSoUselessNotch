import Foundation
import CoreLocation

/// Weather for now and the next six hours from Open-Meteo (free, no key). Location comes from
/// Location Services, rounded to ~1 km before it leaves the Mac; the place name comes from
/// Apple's reverse geocoder. Asks for location only when the weather page is first opened.
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Hour: Identifiable {
        let id: Date
        let temperature: Double
        let code: Int
        let isDay: Bool
    }

    struct Report {
        var place: String?
        var temperature: Double
        var code: Int
        var isDay: Bool
        var high: Double?
        var low: Double?
        var hours: [Hour]
        var fetchedAt: Date
    }

    enum State {
        case idle, locating, loading
        case ready(Report)
        case denied
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private let manager = CLLocationManager()
    private var lastFetch: Date?
    private let fahrenheit = Locale.current.measurementSystem == .us

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Refreshes if there's no report or it's older than 30 minutes.
    func refreshIfNeeded() {
        if let lastFetch, Date().timeIntervalSince(lastFetch) < 1800, case .ready = state { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .locating
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            state = .denied
        default:
            state = .locating
            manager.requestLocation()
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .denied, .restricted: state = .denied
        case .notDetermined: break
        default: if case .locating = state { manager.requestLocation() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        fetch(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.write("weather: location failed: \(error.localizedDescription)")
        if case .ready = state { return }
        state = .failed("Couldn't find your location")
    }

    // MARK: Fetch

    private func fetch(_ location: CLLocation) {
        state = .loading
        // ~1 km precision is plenty for weather.
        let lat = (location.coordinate.latitude * 100).rounded() / 100
        let lon = (location.coordinate.longitude * 100).rounded() / 100
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            .init(name: "latitude", value: String(lat)),
            .init(name: "longitude", value: String(lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "forecast_hours", value: "7"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius")
        ]

        let rounded = CLLocation(latitude: lat, longitude: lon)
        let deliver: (Report?) -> Void = { [weak self] report in
            guard let self else { return }
            if let report {
                self.lastFetch = Date()
                self.state = .ready(report)
                Log.write("weather: \(Int(report.temperature))° code \(report.code) at \(report.place ?? "?")")
            } else {
                self.state = .failed("Weather is unavailable right now")
            }
        }
        let url = comps.url!
        Task {
            async let place = Self.placeName(rounded)
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let report = try JSONDecoder().decode(Response.self, from: data).report(place: await place)
                DispatchQueue.main.async { deliver(report) }
            } catch {
                Log.write("weather: fetch failed: \(error.localizedDescription)")
                DispatchQueue.main.async { deliver(nil) }
            }
        }
    }

    private static func placeName(_ location: CLLocation) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return marks?.first.flatMap { $0.locality ?? $0.subAdministrativeArea ?? $0.name }
    }

    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double]
            let weather_code: [Int]
            let is_day: [Int]
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        let current: Current
        let hourly: Hourly
        let daily: Daily?

        func report(place: String?) -> Report {
            let parser = DateFormatter()
            parser.dateFormat = "yyyy-MM-dd'T'HH:mm"
            // The first hourly entry is the current hour; show the six after it.
            let hours = hourly.time.indices.dropFirst().prefix(6).map { i in
                Hour(id: parser.date(from: hourly.time[i]) ?? Date().addingTimeInterval(Double(i) * 3600),
                     temperature: hourly.temperature_2m[i], code: hourly.weather_code[i], isDay: hourly.is_day[i] == 1)
            }
            return Report(place: place, temperature: current.temperature_2m, code: current.weather_code,
                          isDay: current.is_day == 1, high: daily?.temperature_2m_max.first,
                          low: daily?.temperature_2m_min.first, hours: hours, fetchedAt: Date())
        }
    }

    // MARK: Codes

    /// WMO weather code → SF Symbol.
    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61, 63, 66: return "cloud.rain.fill"
        case 65, 67: return "cloud.heavyrain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 80...82: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorms"
        default: return "—"
        }
    }
}
