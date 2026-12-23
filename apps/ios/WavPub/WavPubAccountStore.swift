import Foundation
import Combine
import WebKit

// MARK: - Models

struct WavPubUser: Codable, Equatable {
    let id: String
    let name: String
    let phone: String
    let avatar: String

    var displayName: String {
        if !name.trimmed.isEmpty { return name.trimmed }
        if !phone.trimmed.isEmpty { return phone.trimmed }
        return "声湃用户"
    }

    var subtitle: String {
        let parts = [phone.trimmed, id.trimmed].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}

struct ServerProgress: Codable, Equatable {
    var pos: Double
    var dur: Double
    var finished: Bool

    init(pos: Double, dur: Double, finished: Bool) {
        self.pos = pos
        self.dur = dur
        self.finished = finished
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pos = (try? container.decode(Double.self, forKey: .pos)) ?? (try? container.decode(Int.self, forKey: .pos)).map(Double.init) ?? 0
        dur = (try? container.decode(Double.self, forKey: .dur)) ?? (try? container.decode(Int.self, forKey: .dur)).map(Double.init) ?? 0
        finished = (try? container.decode(Bool.self, forKey: .finished)) ?? false
    }

    var fraction: Double {
        guard dur > 0 else { return 0 }
        return min(1, max(0, pos / dur))
    }
}

struct ListenerEpisode: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let cover: String?
    let showTitle: String?
    let durationSec: Int
    let durationText: String?
    let url: String?
    let showID: String?
    let position: Double?
    let duration: Double?
    let finished: Bool?

    init(
        id: String,
        title: String,
        cover: String?,
        showTitle: String?,
        durationSec: Int,
        durationText: String?,
        url: String?,
        showID: String? = nil,
        position: Double? = nil,
        duration: Double? = nil,
        finished: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.cover = cover
        self.showTitle = showTitle
        self.durationSec = durationSec
        self.durationText = durationText
        self.url = url
        self.showID = showID
        self.position = position
        self.duration = duration
        self.finished = finished
    }

    var listenProgress: ServerProgress {
        let total = max(duration ?? 0, Double(durationSec))
        return ServerProgress(pos: position ?? 0, dur: total, finished: finished ?? false)
    }
}

extension ListenerEpisode {
    private var detailID: String {
        guard let url, let range = url.range(of: "/e/") else { return "" }
        return String(url[range.upperBound...]).split(separator: "/").first.map(String.init) ?? ""
    }

    var libraryEpisode: Episode {
        Episode(
            id: id,
            episodeID: detailID,
            title: title,
            showID: showID ?? showTitle ?? "",
            showTitle: showTitle ?? "声湃播客",
            showPath: url ?? "",
            path: url ?? "",
            dateText: "声湃账号",
            durationSec: durationSec,
            durationText: durationText ?? (durationSec > 0 ? TimeFormat.chineseDuration(durationSec) : ""),
            cover: cover,
            initial: String((showTitle ?? title).prefix(1)),
            audioURL: "",
            why: "",
            wavpubGUID: id
        )
    }
}

enum AccountError: LocalizedError {
    case notLoggedIn
    case sessionExpired
    case badResponse
    case http(Int)
    case server(code: String, message: String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "请先登录声湃账号"
        case .sessionExpired: return "声湃登录已过期，请重新登录"
        case .badResponse: return "声湃返回了无法识别的数据"
        case .http(let code): return "声湃服务暂时不可用（HTTP \(code)）"
        case .server(let code, let message):
            switch code {
            case "rate_limited": return "操作较频繁，稍后会自动继续同步；播放不受影响"
            case "temporarily_unavailable": return "声湃同步服务暂时不可用；播放不受影响"
            case "listener_capacity": return "收听记录容量已达上限，请稍后重试"
            case "queue_capacity": return "待播列表已满，请先移除部分单集"
            default: return message?.isEmpty == false ? message! : "声湃同步失败（\(code)）"
            }
        case .network(let message): return "网络异常：\(message)"
        }
    }
}

// MARK: - Keychain

enum WavPubKeychain {
    private static let service = "pub.wav.companion.account"
    private static let tokenKey = "wavpub.token"
    private static let refreshKey = "wavpub.refresh"

    static var token: String? { read(tokenKey) }
    static var refresh: String? { read(refreshKey) }

    static func save(token: String, refreshToken: String) {
        write(token, account: tokenKey)
        write(refreshToken, account: refreshKey)
    }

    static func clear() {
        write(nil, account: tokenKey)
        write(nil, account: refreshKey)
    }

    private static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        let value = String(data: data, encoding: .utf8)?.trimmed ?? ""
        return value.isEmpty ? nil : value
    }

    private static func write(_ value: String?, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let value, !value.isEmpty {
            let data = Data(value.utf8)
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var add = query
                add[kSecValueData as String] = data
                add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                SecItemAdd(add as CFDictionary, nil)
            }
        } else {
            SecItemDelete(query as CFDictionary)
        }
    }
}

// MARK: - Store

/// Uses the user's own WavPub account: the login is performed on the official
/// wav.pub login page in WKWebView, then the app reads the issued token and
/// talks to the same public listener endpoints the website uses
/// (`/api/me`, `/api/auth/refresh`, `/api/listener/hello`, `/api/listener/state`,
/// `/api/listener/progress`, `/api/listener/queue/*`).
@MainActor
final class WavPubAccountStore: ObservableObject {
    @Published private(set) var user: WavPubUser?
    @Published private(set) var isRestoring = true
    @Published private(set) var isSyncing = false
    @Published private(set) var isReporting = false
    @Published private(set) var lastSyncAt: Date?
    @Published var syncNotice: String?
    @Published private(set) var progress: [String: ServerProgress] = [:]
    @Published private(set) var queue: [ListenerEpisode] = []
    @Published private(set) var recent: [ListenerEpisode] = []

    private var token: String?
    private var refreshToken: String?
    private var requestedProgressIDs = Set<String>()
    private var syncChain: Task<Void, Never>?
    private var refreshTask: Task<Void, Error>?
    private var queueReorderChain: Task<Void, Never>?
    private var lastServerQueue: [ListenerEpisode] = []
    private let session: URLSession

    init() {
        token = WavPubKeychain.token
        refreshToken = WavPubKeychain.refresh
        #if DEBUG
        if token == nil, let debugToken = ProcessInfo.processInfo.environment["WAVPUB_DEBUG_TOKEN"], !debugToken.isEmpty {
            token = debugToken
            refreshToken = ProcessInfo.processInfo.environment["WAVPUB_DEBUG_REFRESH"]
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: "wavpub.cachedUser"),
           let cached = try? JSONDecoder().decode(WavPubUser.self, from: data) {
            user = cached
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
        isRestoring = token != nil
    }

    var isLoggedIn: Bool { token != nil && user != nil }

    // MARK: Session lifecycle

    func bootstrap() async {
        guard let savedToken = token, !savedToken.isEmpty else {
            isRestoring = false
            user = nil
            return
        }
        isRestoring = true
        defer { isRestoring = false }
        do {
            let me = try await fetchMe()
            user = me
            cacheUser(me)
            await pullState()
        } catch {
            if let accountError = error as? AccountError, case .sessionExpired = accountError {
                clearAuth(notice: "声湃登录已过期，请重新登录")
            } else if user != nil {
                // Offline / temporary network failure: keep the cached profile and token.
                syncNotice = "暂时无法连接声湃账号：\(friendly(error))"
            } else {
                clearAuth(notice: "登录验证失败：\(friendly(error))")
            }
        }
    }

    private func cacheUser(_ value: WavPubUser) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: "wavpub.cachedUser")
        }
    }

    /// Called after the embedded wav.pub login page writes its token to localStorage.
    func login(token: String, refreshToken: String) async {
        let cleanToken = token.trimmed
        guard !cleanToken.isEmpty else {
            syncNotice = "登录页没有返回有效令牌，请重试"
            isRestoring = false
            return
        }
        self.token = cleanToken
        self.refreshToken = refreshToken.trimmed
        WavPubKeychain.save(token: cleanToken, refreshToken: refreshToken.trimmed)
        isRestoring = true
        syncNotice = nil
        defer { isRestoring = false }
        do {
            let me = try await fetchMe()
            user = me
            cacheUser(me)
            await pullState()
        } catch {
            clearAuth(notice: "登录验证失败：\(friendly(error))")
        }
    }

    func logout() async {
        let refresh = refreshToken
        if let refresh, !refresh.isEmpty {
            var request = URLRequest(url: URL(string: "\(serverBase)/api/auth/logout")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 8
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["refresh_token": refresh])
            _ = try? await session.data(for: request)
        }
        clearAuth(notice: nil)
        await WavWebSession.clear()
    }

    func syncNow() async {
        guard isLoggedIn else { return }
        if user == nil { user = try? await fetchMe() }
        requestedProgressIDs.removeAll()
        await pullState()
    }

    private func clearAuth(notice: String?) {
        token = nil
        refreshToken = nil
        WavPubKeychain.clear()
        user = nil
        UserDefaults.standard.removeObject(forKey: "wavpub.cachedUser")
        progress = [:]
        queue = []
        recent = []
        lastServerQueue = []
        queueReorderChain?.cancel()
        queueReorderChain = nil
        requestedProgressIDs.removeAll()
        lastSyncAt = nil
        isRestoring = false
        syncNotice = notice
    }

    private func friendly(_ error: Error) -> String {
        if let accountError = error as? AccountError { return accountError.errorDescription ?? "同步失败" }
        return FeedStore.friendlyMessage(error)
    }

    // MARK: Reading progress / state

    func listenState(for episode: Episode) -> ServerProgress? {
        guard let id = episode.syncID else { return nil }
        return progress[id]
    }

    func resumePosition(for episode: Episode) -> Double? {
        guard let id = episode.syncID, let state = progress[id], !state.finished, state.pos >= 5 else { return nil }
        if state.dur > 0, state.pos >= state.dur - 10 { return nil }
        return state.pos
    }

    func isInQueue(_ episode: Episode) -> Bool {
        guard let id = episode.syncID else { return false }
        return queue.contains { $0.id == id }
    }

    /// Fetches progress for episode ids not yet known locally.
    func ensureProgress(for episodes: [Episode]) async {
        guard isLoggedIn else { return }
        var seen = Set<String>()
        let ids = episodes.compactMap(\.syncID).filter { seen.insert($0).inserted }
        let missing = ids.filter { progress[$0] == nil && !requestedProgressIDs.contains($0) }
        guard !missing.isEmpty else { return }
        for chunk in stride(from: 0, to: missing.count, by: 30).map({ Array(missing[$0..<min($0 + 30, missing.count)]) }) {
            do {
                let joined = chunk.joined(separator: ",")
                guard let escaped = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { continue }
                let (_, data) = try await send(path: "/api/listener/state?eps=\(escaped)", method: "GET")
                if let parsed = Self.parseState(data), let serverProgress = parsed.progress {
                    for (id, state) in serverProgress { progress[id] = state }
                    if let queue = parsed.queue {
                        self.queue = queue
                        lastServerQueue = queue
                    }
                    if let recent = parsed.recent { self.recent = recent }
                }
                requestedProgressIDs.formUnion(chunk)
                lastSyncAt = Date()
            } catch {
                // Progress prefetch is best-effort; explicit sync still surfaces errors.
                break
            }
        }
    }

    func pullState() async {
        guard isLoggedIn else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let (_, data) = try await send(path: "/api/listener/hello", method: "POST", body: [:])
            applyState(data)
            requestedProgressIDs.removeAll()
            lastSyncAt = Date()
            syncNotice = nil
        } catch {
            syncNotice = friendly(error)
        }
    }

    private func applyState(_ data: Data) {
        guard let parsed = Self.parseState(data) else { return }
        if let serverProgress = parsed.progress { progress = serverProgress }
        if let queue = parsed.queue {
            self.queue = queue
            lastServerQueue = queue
        }
        if let recent = parsed.recent { self.recent = recent }
    }

    // MARK: Reporting progress / status

    func reportProgress(episode: Episode, position: Double, duration: Double, finished: Bool) {
        guard isLoggedIn, let id = episode.syncID, duration > 0 else { return }
        let clamped = min(max(position, 0), duration)
        let floorDuration = floor(duration)
        if finished {
            progress[id] = ServerProgress(pos: floorDuration, dur: floorDuration, finished: true)
            queue.removeAll { $0.id == id }
            enqueueSync { [weak self] in
                await self?.sendFinished(id: id, duration: duration)
            }
        } else {
            guard clamped >= 1 else { return }
            var state = progress[id] ?? ServerProgress(pos: clamped, dur: duration, finished: false)
            state.pos = floor(clamped)
            state.dur = floorDuration
            state.finished = false
            progress[id] = state
            enqueueSync { [weak self] in
                await self?.sendProgress(id: id, position: clamped, duration: duration)
            }
        }
    }

    func addToQueue(_ episode: Episode) async {
        guard isLoggedIn else {
            syncNotice = "请先登录声湃账号"
            return
        }
        guard let id = episode.syncID else {
            syncNotice = "这一期没有声湃单集 ID，无法加入待播"
            return
        }
        do {
            let (_, data) = try await send(path: "/api/listener/queue/add", method: "POST", body: [
                "episode_id": id,
                "where": "last",
            ])
            if let parsed = Self.parseState(data) {
                if let queue = parsed.queue {
                    self.queue = queue
                    lastServerQueue = queue
                }
                if let serverProgress = parsed.progress { progress = serverProgress }
                if let recent = parsed.recent { self.recent = recent }
            } else if !queue.contains(where: { $0.id == id }) {
                queue.append(ListenerEpisode(
                    id: id,
                    title: episode.title,
                    cover: episode.cover,
                    showTitle: episode.showTitle,
                    durationSec: episode.durationSec,
                    durationText: episode.durationText,
                    url: episode.path,
                    showID: episode.showID
                ))
            }
            if lastServerQueue.isEmpty { lastServerQueue = queue }
            lastSyncAt = Date()
            syncNotice = "已加入待播，会同步到你的声湃账号"
        } catch {
            syncNotice = friendly(error)
        }
    }

    func removeFromQueue(_ episode: ListenerEpisode) async {
        guard isLoggedIn else { return }
        let previous = queue
        queue.removeAll { $0.id == episode.id }
        do {
            let (_, data) = try await send(path: "/api/listener/queue/remove", method: "POST", body: [
                "episode_id": episode.id,
            ])
            let parsed = Self.parseState(data)
            if let parsed {
                if let queue = parsed.queue {
                    self.queue = queue
                    lastServerQueue = queue
                }
                if let serverProgress = parsed.progress { progress = serverProgress }
                if let recent = parsed.recent { self.recent = recent }
            }
            if parsed?.queue == nil {
                lastServerQueue = queue
            }
            lastSyncAt = Date()
            syncNotice = "已移出待播"
        } catch {
            queue = previous
            syncNotice = friendly(error)
        }
    }

    func moveQueueItem(_ sourceID: String, to targetID: String) async {
        guard isLoggedIn, sourceID != targetID,
              let sourceIndex = queue.firstIndex(where: { $0.id == sourceID }),
              let targetIndex = queue.firstIndex(where: { $0.id == targetID }) else { return }
        var updated = queue
        let moved = updated.remove(at: sourceIndex)
        let insertionIndex = min(targetIndex, updated.count)
        updated.insert(moved, at: insertionIndex)
        queue = updated

        let desiredIDs = updated.map(\.id)
        let previousChain = queueReorderChain
        let task = Task { @MainActor [weak self] in
            await previousChain?.value
            await self?.sendQueueOrder(desiredIDs)
        }
        queueReorderChain = task
        await task.value
    }

    private func sendQueueOrder(_ ids: [String]) async {
        guard isLoggedIn else { return }
        do {
            let (_, data) = try await send(path: "/api/listener/queue/reorder", method: "POST", body: [
                "ids": ids,
            ])
            let isLatestLocalOrder = queue.map(\.id) == ids
            if let parsed = Self.parseState(data) {
                if let serverQueue = parsed.queue {
                    lastServerQueue = serverQueue
                    if isLatestLocalOrder { queue = serverQueue }
                } else if isLatestLocalOrder {
                    lastServerQueue = queue
                }
                if let serverProgress = parsed.progress { progress = serverProgress }
                if let recent = parsed.recent { self.recent = recent }
            } else if isLatestLocalOrder {
                lastServerQueue = queue
            }
            lastSyncAt = Date()
            if isLatestLocalOrder {
                syncNotice = "待播顺序已同步到你的声湃账号"
            }
        } catch {
            if queue.map(\.id) == ids {
                queue = lastServerQueue
                syncNotice = "调整顺序失败：\(friendly(error))"
            }
        }
    }

    private func enqueueSync(_ operation: @escaping @MainActor () async -> Void) {
        let previous = syncChain
        syncChain = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func sendProgress(id: String, position: Double, duration: Double) async {
        isReporting = true
        defer { isReporting = false }
        do {
            _ = try await send(path: "/api/listener/progress", method: "POST", body: [
                "episode_id": id,
                "position": position,
                "duration": duration,
            ])
            lastSyncAt = Date()
            syncNotice = nil
        } catch {
            syncNotice = friendly(error)
        }
    }

    private func sendFinished(id: String, duration: Double) async {
        isReporting = true
        defer { isReporting = false }
        do {
            let (_, data) = try await send(path: "/api/listener/queue/finish", method: "POST", body: [
                "episode_id": id,
                "duration": duration,
            ])
            if let parsed = Self.parseState(data) {
                if let serverProgress = parsed.progress { progress = serverProgress }
                if let queue = parsed.queue {
                    self.queue = queue
                    lastServerQueue = queue
                }
                if let recent = parsed.recent { self.recent = recent }
            }
            progress[id] = ServerProgress(pos: floor(duration), dur: floor(duration), finished: true)
            queue.removeAll { $0.id == id }
            lastServerQueue.removeAll { $0.id == id }
            lastSyncAt = Date()
            syncNotice = nil
        } catch {
            // Fallback: at least persist the final position as a normal progress update.
            do {
                _ = try await send(path: "/api/listener/progress", method: "POST", body: [
                    "episode_id": id,
                    "position": duration,
                    "duration": duration,
                ])
                lastSyncAt = Date()
                syncNotice = "已听完，但待播状态同步失败：\(friendly(error))"
            } catch {
                syncNotice = friendly(error)
            }
        }
    }

    // MARK: Networking

    private func fetchMe() async throws -> WavPubUser {
        let (_, data) = try await send(path: "/api/me", method: "GET")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AccountError.badResponse
        }
        let dict = (root["user"] as? [String: Any]) ?? root
        let id = Self.string(dict["id"]) ?? Self.string(dict["uid"]) ?? ""
        let name = Self.string(dict["name"]) ?? Self.string(dict["nickname"]) ?? Self.string(dict["display_name"]) ?? Self.string(dict["username"]) ?? ""
        let phone = Self.string(dict["phone"]) ?? Self.string(dict["phone_masked"]) ?? Self.string(dict["mobile"]) ?? ""
        let avatar = Self.string(dict["avatar"]) ?? Self.string(dict["avatar_url"]) ?? Self.string(dict["picture"]) ?? ""
        if id.isEmpty && name.isEmpty && phone.isEmpty && dict["user"] == nil && root["user"] == nil {
            // Some deployments return a nested data object.
            if let nested = root["data"] as? [String: Any], nested["user"] != nil {
                let inner = (nested["user"] as? [String: Any]) ?? nested
                return WavPubUser(
                    id: Self.string(inner["id"]) ?? "",
                    name: Self.string(inner["name"]) ?? Self.string(inner["nickname"]) ?? "声湃用户",
                    phone: Self.string(inner["phone"]) ?? Self.string(inner["phone_masked"]) ?? "",
                    avatar: Self.string(inner["avatar"]) ?? ""
                )
            }
        }
        return WavPubUser(id: id, name: name.isEmpty ? "声湃用户" : name, phone: phone, avatar: avatar)
    }

    private func send(
        path: String,
        method: String,
        body: [String: Any]? = nil,
        authorized: Bool = true,
        allowRefreshRetry: Bool = true
    ) async throws -> (Int, Data) {
        if authorized {
            guard let token, !token.isEmpty else { throw AccountError.notLoggedIn }
            _ = token
        }
        let (status, data) = try await rawSend(path: path, method: method, body: body, authorized: authorized, tokenOverride: nil)
        if status == 401, authorized, allowRefreshRetry {
            try await ensureFreshToken()
            let retried = try await rawSend(path: path, method: method, body: body, authorized: true, tokenOverride: nil)
            return try validate(status: retried.0, data: retried.1)
        }
        return try validate(status: status, data: data)
    }

    /// Release builds always use wav.pub. Debug builds may point account calls at
    /// a local mock server for automated verification (WAVPUB_ACCOUNT_BASE_URL).
    private var serverBase: String {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["WAVPUB_ACCOUNT_BASE_URL"], !override.isEmpty {
            return override.hasSuffix("/") ? String(override.dropLast()) : override
        }
        #endif
        return "https://wav.pub"
    }

    private func rawSend(path: String, method: String, body: [String: Any]?, authorized: Bool, tokenOverride: String?) async throws -> (Int, Data) {
        guard let url = URL(string: "\(serverBase)\(path)") else { throw AccountError.badResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://wav.pub", forHTTPHeaderField: "Origin")
        request.setValue("https://wav.pub/", forHTTPHeaderField: "Referer")
        request.setValue("WavPubCompanion/0.1 (iOS; listener sync)", forHTTPHeaderField: "User-Agent")
        if authorized {
            let bearer = tokenOverride ?? token ?? ""
            if !bearer.isEmpty {
                request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            }
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AccountError.badResponse }
            return (http.statusCode, data)
        } catch let error as AccountError {
            throw error
        } catch {
            throw AccountError.network(error.localizedDescription)
        }
    }

    private func validate(status: Int, data: Data) throws -> (Int, Data) {
        if (200..<300).contains(status) { return (status, data) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = Self.string(json?["code"]) ?? "http_\(status)"
        let message = Self.string(json?["message"]) ?? Self.string(json?["error"])
        if status == 401 { throw AccountError.sessionExpired }
        if status == 429 || status == 503 || json?["code"] != nil {
            throw AccountError.server(code: code, message: message)
        }
        throw AccountError.http(status)
    }

    private func ensureFreshToken() async throws {
        if let refreshTask {
            try await refreshTask.value
            return
        }
        let task = Task { try await self.performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    private func performRefresh() async throws {
        guard let refresh = refreshToken, !refresh.isEmpty else { throw AccountError.sessionExpired }
        let (status, data) = try await rawSend(
            path: "/api/auth/refresh",
            method: "POST",
            body: ["refresh_token": refresh],
            authorized: false,
            tokenOverride: nil
        )
        guard (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newToken = Self.string(json["token"]), !newToken.isEmpty else {
            throw AccountError.sessionExpired
        }
        let newRefresh = Self.string(json["refresh_token"]) ?? Self.string(json["refreshToken"]) ?? refresh
        token = newToken
        refreshToken = newRefresh
        WavPubKeychain.save(token: newToken, refreshToken: newRefresh)
    }

    // MARK: Parsing helpers

    private struct ParsedState {
        var progress: [String: ServerProgress]?
        var queue: [ListenerEpisode]?
        var recent: [ListenerEpisode]?
    }

    private static func parseState(_ data: Data) -> ParsedState? {
        guard !data.isEmpty, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard json["progress"] != nil || json["queue"] != nil || json["recent"] != nil || json["logged_in"] != nil else { return nil }
        var state = ParsedState()
        if let rawProgress = json["progress"] as? [String: Any] {
            var parsed: [String: ServerProgress] = [:]
            for (id, value) in rawProgress {
                guard let dict = value as? [String: Any] else { continue }
                let pos = number(dict["pos"]) ?? number(dict["position"]) ?? 0
                let dur = number(dict["dur"]) ?? number(dict["duration"]) ?? 0
                let finished = (dict["finished"] as? Bool) ?? false
                parsed[id] = ServerProgress(pos: pos, dur: dur, finished: finished)
            }
            state.progress = parsed
        }
        if let rawQueue = json["queue"] as? [Any] {
            state.queue = parseListenerEpisodes(rawQueue)
        }
        if let rawRecent = json["recent"] as? [Any] {
            state.recent = parseListenerEpisodes(rawRecent)
        }
        return state
    }

    private static func parseListenerEpisodes(_ raw: [Any]) -> [ListenerEpisode] {
        var output: [ListenerEpisode] = []
        for element in raw {
            if let id = element as? String, !id.isEmpty {
                output.append(ListenerEpisode(id: id, title: "单集", cover: nil, showTitle: nil, durationSec: 0, durationText: nil, url: nil))
                continue
            }
            guard let dict = element as? [String: Any] else { continue }
            // Episode cards are returned directly in `queue`; `recent` entries may
            // wrap the card in an `episode` / `item` object.
            let card = (dict["episode"] as? [String: Any]) ?? (dict["item"] as? [String: Any]) ?? (dict["podcast_episode"] as? [String: Any]) ?? dict
            guard let id = string(card["id"]) ?? string(dict["episode_id"]) ?? string(card["episode_id"]) ?? string(card["download_id"]) else { continue }
            let title = string(card["title"]) ?? string(card["name"]) ?? string(card["episode_title"]) ?? string(dict["title"]) ?? "未命名单集"
            let podcast = card["podcast"] as? [String: Any]
            let showTitle = string(podcast?["title"]) ?? string(card["show_title"]) ?? string(card["podcast_title"])
            let showID = string(podcast?["pub_id"]) ?? string(podcast?["id"]) ?? string(card["show_id"]) ?? string(card["podcast_id"])
            let cover = string(card["cover"]) ?? string(card["cover_url"])
            let durationSec = Int(number(card["duration_sec"]) ?? number(card["duration"]) ?? 0)
            let durationText = string(card["dur_text"]) ?? string(card["duration_text"])
            let url = string(card["url"]) ?? string(card["path"])
            let progress = (dict["progress"] as? [String: Any]) ?? (card["progress"] as? [String: Any])
            let position = number(progress?["pos"]) ?? number(progress?["position"])
            let duration = number(progress?["dur"]) ?? number(progress?["duration"]) ?? number(card["duration_sec"]) ?? number(card["duration"])
            let finished = progress?["finished"] as? Bool
            output.append(ListenerEpisode(
                id: id,
                title: title,
                cover: cover,
                showTitle: showTitle,
                durationSec: durationSec,
                durationText: durationText,
                url: url,
                showID: showID,
                position: position,
                duration: duration,
                finished: finished
            ))
        }
        return output
    }

    private static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }
}

enum WavWebSession {
    /// Clears wav.pub cookies/localStorage from the embedded login web view.
    @MainActor
    static func clear() async {
        let store = WKWebsiteDataStore.default()
        await withCheckedContinuation { continuation in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }
}
