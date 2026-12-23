import Foundation
import Combine

struct SearchRequest: Equatable {
    let q: String
    var maxdur: Int? = nil
    var mindur: Int? = nil
    var cat: String? = nil

    var cacheKey: String {
        "\(q)|\(maxdur ?? 0)|\(mindur ?? 0)|\(cat ?? "")"
    }
}

/// Calls wav.pub's own public search API directly from the app. The service
/// handles cache, throttling and 429 backoff; this store only issues requests
/// on explicit submit / suggestion tap and ignores superseded results.
@MainActor
final class WavSearchStore: ObservableObject {
    @Published private(set) var payload: SearchPayload?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var retryAfter: Int?
    @Published private(set) var retryAt: Date?

    private var cache: [String: SearchPayload] = [:]
    private var activeKey = ""
    private var task: Task<Void, Never>?

    func search(_ request: SearchRequest) {
        let key = request.cacheKey
        activeKey = key
        task?.cancel()
        retryAfter = nil
        retryAt = nil
        errorMessage = nil
        if let cached = cache[key] {
            payload = cached
            isLoading = false
            return
        }
        payload = nil
        isLoading = true
        task = Task { [weak self] in
            await self?.perform(request, key: key)
        }
    }

    func reset() {
        task?.cancel()
        activeKey = ""
        payload = nil
        isLoading = false
        errorMessage = nil
        retryAfter = nil
        retryAt = nil
    }

    private func perform(_ request: SearchRequest, key: String) async {
        do {
            try await Task.sleep(nanoseconds: 300_000_000)
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        do {
            let decoded = try await WavPubCatalogService.shared.search(request)
            guard !Task.isCancelled, activeKey == key else { return }
            if decoded.stale != true, decoded.localFallback != true {
                cache[key] = decoded
            }
            payload = decoded
            errorMessage = nil
            retryAfter = decoded.retryAfter
            retryAt = decoded.retryAfter.map { Date().addingTimeInterval(TimeInterval($0)) }
            isLoading = false
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch let error as WavPubCatalogError {
            guard activeKey == key else { return }
            if case .rateLimited(let wait, let message) = error {
                let seconds = max(1, wait ?? 30)
                retryAfter = seconds
                retryAt = Date().addingTimeInterval(TimeInterval(seconds))
                errorMessage = message
                payload = nil
                isLoading = false
                return
            }
            finishWithError(error.errorDescription ?? "声湃搜索暂时不可用，请稍后重试", key: key)
        } catch {
            guard activeKey == key else { return }
            finishWithError(FeedStore.friendlyMessage(error), key: key)
        }
    }

    private func finishWithError(_ message: String, key: String) {
        guard activeKey == key else { return }
        payload = nil
        errorMessage = message
        retryAfter = nil
        retryAt = nil
        isLoading = false
    }
}
