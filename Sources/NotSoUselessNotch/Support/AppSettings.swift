import Foundation
import Combine

enum LyricsStyle: String, CaseIterable, Identifiable {
    case lines, bigWords, lens, stars, terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lines: return "Lines"
        case .bigWords: return "Big Words"
        case .lens: return "Lens"
        case .stars: return "Stars"
        case .terminal: return "Terminal"
        }
    }

    var symbol: String {
        switch self {
        case .lines: return "text.alignleft"
        case .bigWords: return "textformat.size.larger"
        case .lens: return "camera.aperture"
        case .stars: return "sparkles"
        case .terminal: return "terminal"
        }
    }

    var next: LyricsStyle {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// User choices that persist between launches.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var lyricsStyle: LyricsStyle {
        didSet { UserDefaults.standard.set(lyricsStyle.rawValue, forKey: "lyricsStyle") }
    }

    /// Open island in Liquid Glass (true) or solid black with the cover gradient (false).
    @Published var islandGlass: Bool {
        didSet { UserDefaults.standard.set(islandGlass, forKey: "islandGlass") }
    }

    /// Show the glass player on the lock screen.
    @Published var lockScreenPlayer: Bool {
        didSet { UserDefaults.standard.set(lockScreenPlayer, forKey: "lockScreenPlayer") }
    }

    /// The lock-screen card's bottom edge, as a fraction of the screen height from the bottom.
    /// The default sits just above the password field.
    @Published var cardBottom: Double {
        didSet { UserDefaults.standard.set(cardBottom, forKey: "cardBottom") }
    }
    static let defaultCardBottom = 0.21

    /// How long files stay in the tray.
    @Published var trayLifetime: TrayLifetime {
        didSet { UserDefaults.standard.set(trayLifetime.rawValue, forKey: "trayLifetimeHours") }
    }

    /// The welcome tour has been completed (or skipped).
    @Published var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "hasOnboarded") }
    }

    private init() {
        let d = UserDefaults.standard
        lyricsStyle = d.string(forKey: "lyricsStyle").flatMap(LyricsStyle.init) ?? .lines
        islandGlass = d.object(forKey: "islandGlass") as? Bool ?? true
        lockScreenPlayer = d.object(forKey: "lockScreenPlayer") as? Bool ?? true
        cardBottom = d.object(forKey: "cardBottom") as? Double ?? Self.defaultCardBottom
        trayLifetime = TrayLifetime(rawValue: d.integer(forKey: "trayLifetimeHours")) ?? .day
        hasOnboarded = d.bool(forKey: "hasOnboarded")
    }
}

enum TrayLifetime: Int, CaseIterable, Identifiable {
    case hour = 1, sixHours = 6, day = 24, threeDays = 72, week = 168

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) * 3600 }
    var title: String {
        switch self {
        case .hour: return "1 hour"
        case .sixHours: return "6 hours"
        case .day: return "1 day"
        case .threeDays: return "3 days"
        case .week: return "1 week"
        }
    }
}
