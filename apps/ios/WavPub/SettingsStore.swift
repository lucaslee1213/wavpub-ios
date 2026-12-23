import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let presets = [5, 10, 15, 30, 45, 60]

    @Published var appearance: AppearanceMode { didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearanceMode") } }
    @Published var skipBackward: Int { didSet { UserDefaults.standard.set(skipBackward, forKey: "skipBackward") } }
    @Published var skipForward: Int { didSet { UserDefaults.standard.set(skipForward, forKey: "skipForward") } }
    @Published var wifiOnlyDownloads: Bool { didSet { UserDefaults.standard.set(wifiOnlyDownloads, forKey: "wifiOnlyDownloads") } }
    @Published var autoTranscribeOnPlay: Bool { didSet { UserDefaults.standard.set(autoTranscribeOnPlay, forKey: "autoTranscribeOnPlay") } }

    init() {
        let defaults = UserDefaults.standard
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "system") ?? .system
        let storedBack = defaults.object(forKey: "skipBackward") as? Int
        let storedForward = defaults.object(forKey: "skipForward") as? Int
        skipBackward = Self.clamp(storedBack ?? 15)
        skipForward = Self.clamp(storedForward ?? 30)
        wifiOnlyDownloads = defaults.object(forKey: "wifiOnlyDownloads") as? Bool ?? false
        autoTranscribeOnPlay = defaults.object(forKey: "autoTranscribeOnPlay") as? Bool ?? true
    }

    var preferredColorScheme: ColorScheme? { appearance.colorScheme }

    private static func clamp(_ value: Int) -> Int { min(300, max(1, value)) }

    func setBackward(_ value: Int) { skipBackward = Self.clamp(value) }
    func setForward(_ value: Int) { skipForward = Self.clamp(value) }
}
