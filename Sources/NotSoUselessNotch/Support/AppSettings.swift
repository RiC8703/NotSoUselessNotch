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

    private init() {
        lyricsStyle = UserDefaults.standard.string(forKey: "lyricsStyle").flatMap(LyricsStyle.init) ?? .lines
        islandGlass = UserDefaults.standard.object(forKey: "islandGlass") as? Bool ?? true
    }
}
