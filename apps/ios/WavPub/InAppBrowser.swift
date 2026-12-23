import SafariServices
import UIKit

/// Presents links that need a browser inside the app with SFSafariViewController,
/// instead of leaving the client for the system browser. Works from any screen,
/// including sheets and full-screen covers, by walking to the top-most controller.
@MainActor
enum InAppBrowser {
    static func present(_ url: URL) {
        guard let top = topViewController() else { return }
        if top is SFSafariViewController { return }
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        config.barCollapsingEnabled = true
        let safari = SFSafariViewController(url: url, configuration: config)
        safari.dismissButtonStyle = .close
        safari.modalPresentationStyle = .pageSheet
        top.present(safari, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first(where: { !$0.isHidden })
        guard var top = window?.rootViewController else { return nil }
        var guardCount = 0
        while guardCount < 20 {
            guardCount += 1
            if let presented = top.presentedViewController, !presented.isBeingDismissed {
                top = presented
                continue
            }
            if let nav = top as? UINavigationController, let visible = nav.visibleViewController, visible !== top {
                top = visible
                continue
            }
            if let tab = top as? UITabBarController, let selected = tab.selectedViewController, selected !== top {
                top = selected
                continue
            }
            break
        }
        if top is UIAlertController, let presenter = top.presentingViewController {
            return presenter
        }
        return top
    }
}
