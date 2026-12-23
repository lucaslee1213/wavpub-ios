import SwiftUI
import Foundation

enum AppTab: Hashable {
    case discover
    case categories
    case search
    case library
}

enum LibraryRoute: Hashable {
    case settings
    case about
}

enum RecentSearches {
    private static let key = "recentSearches"
    private static let limit = 8

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ raw: String) {
        let term = raw.trimmed
        guard !term.isEmpty else { return }
        var items = load().filter { $0 != term }
        items.insert(term, at: 0)
        if items.count > limit { items = Array(items.prefix(limit)) }
        UserDefaults.standard.set(items, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: AppTab = .discover
    @Published var searchQuery: String = ""
    @Published var showingPlayer = false
    @Published var autoOpenLyrics = false
    @Published var homeScrollTarget: String?
    @Published var presentedEpisode: Episode?
    @Published var presentedPodcast: PodcastRef?
    @Published var presentedBrand: BrandRef?
    @Published var presentedCategory: PodcastCategory?
    @Published var showLoginSheet = false
    @Published var pendingSearchFocus = false
    @Published var searchFocusToken = 0
    @Published var searchExecutionToken = 0
    @Published var libraryPath: [LibraryRoute] = []

    /// Tapping the Discover search bar switches to the Search tab and focuses its field.
    func openSearch() {
        searchQuery = ""
        pendingSearchFocus = true
        searchFocusToken += 1
        selectedTab = .search
    }

    /// Runs a concrete query (topic chip, suggestion, submitted text) in the Search tab.
    func search(_ query: String) {
        let cleaned = query.trimmed
        searchQuery = cleaned
        if !cleaned.isEmpty { RecentSearches.add(cleaned) }
        pendingSearchFocus = false
        searchExecutionToken += 1
        selectedTab = .search
    }
}
