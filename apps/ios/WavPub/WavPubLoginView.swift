import SwiftUI
import WebKit

/// Embedded official wav.pub login page. When the page writes its session into
/// localStorage (`one.token` / `one.refresh`), the token is handed to the app.
struct WavPubLoginView: View {
    let onToken: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var reloadID = 0

    var body: some View {
        NavigationStack {
            ZStack {
                WavPubLoginWebView(
                    isLoading: $isLoading,
                    loadError: $loadError,
                    reloadID: reloadID,
                    onToken: { token, refresh in
                        onToken(token, refresh)
                        dismiss()
                    }
                )
                .opacity(loadError == nil ? 1 : 0)
                if isLoading, loadError == nil {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在打开声湃登录页…").font(.footnote).foregroundStyle(Color.wpMuted)
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if let loadError {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 30)).foregroundStyle(Color.wpPurple)
                        Text("登录页加载失败").font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
                        Text(loadError).font(.footnote).foregroundStyle(Color.wpMuted).multilineTextAlignment(.center).lineSpacing(3)
                        Button("重新加载") {
                            self.loadError = nil
                            self.isLoading = true
                            self.reloadID += 1
                        }
                        .buttonStyle(PillButtonStyle(filled: true))
                    }
                    .padding(24)
                }
            }
            .background(Color.wpBackground)
            .navigationTitle("登录声湃账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct WavPubLoginWebView: UIViewRepresentable {
    @Binding var isLoading: Bool
    @Binding var loadError: String?
    let reloadID: Int
    let onToken: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.keyboardDismissMode = .interactive
        context.coordinator.webView = webView
        let initialURL = URL(string: "https://wav.pub/login?redirect=%2Fme")!
        webView.load(URLRequest(url: initialURL))
        context.coordinator.startPolling()
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if reloadID != context.coordinator.lastReloadID {
            context.coordinator.lastReloadID = reloadID
            context.coordinator.resetForReload()
            uiView.load(URLRequest(url: URL(string: "https://wav.pub/login?redirect=%2Fme")!))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WavPubLoginWebView
        weak var webView: WKWebView?
        private var timer: Timer?
        private var completed = false
        var lastReloadID = 0

        init(parent: WavPubLoginWebView) {
            self.parent = parent
        }

        func resetForReload() {
            completed = false
            startPolling()
        }

        func startPolling() {
            stopPolling()
            timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                self?.checkLocalStorage()
            }
        }

        func stopPolling() {
            timer?.invalidate()
            timer = nil
        }

        private func checkLocalStorage() {
            guard !completed, let webView else { return }
            let script = "JSON.stringify({token: localStorage.getItem('one.token') || '', refresh: localStorage.getItem('one.refresh') || ''})"
            webView.evaluateJavaScript(script) { [weak self] result, _ in
                guard let self, !self.completed else { return }
                let raw: String?
                if let text = result as? String {
                    raw = text
                } else if let dict = result as? [String: Any] {
                    raw = nil
                    self.finish(token: dict["token"] as? String ?? "", refresh: dict["refresh"] as? String ?? "")
                    return
                } else {
                    raw = nil
                }
                guard let raw, let data = raw.data(using: .utf8),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                self.finish(token: dict["token"] as? String ?? "", refresh: dict["refresh"] as? String ?? "")
            }
        }

        private func finish(token: String, refresh: String) {
            let clean = token.trimmed
            guard !clean.isEmpty, !completed else { return }
            completed = true
            stopPolling()
            Task { @MainActor [weak self] in
                self?.parent.onToken(clean, refresh.trimmed)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.isLoading = false
                self.parent.loadError = nil
            }
            checkLocalStorage()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        private func handle(_ error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                self.parent.isLoading = false
                self.parent.loadError = "无法打开 wav.pub 登录页：\(error.localizedDescription)（请确认网络可访问 wav.pub）"
            }
        }
    }
}
