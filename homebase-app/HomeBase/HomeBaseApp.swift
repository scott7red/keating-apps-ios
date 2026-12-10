import SwiftUI
import UIKit
import WebKit

/// Bright Bulb by Plumbline Systems (Home Base until 2026-12-10): the iPhone app for plumbline-home-base.vercel.app
/// (also served at brightbulb-app.vercel.app).
/// The web app is the product (hotels, hospitals, stadiums and event centers, schools and residence halls:
/// spaces, tickets, events, cleaning and service records); this shell adds a full-screen native container,
/// pull to refresh, an offline screen, native confirmation dialogs, printing (the QR posters), and opens
/// outside links in Safari.
@main
struct HomeBaseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

enum Site {
    static let home = URL(string: "https://plumbline-home-base.vercel.app/")!
    /// Hosts that load inside the app. Everything else opens in Safari or the right app.
    static let inAppHosts: Set<String> = [
        "plumbline-home-base.vercel.app",
        "brightbulb-app.vercel.app",
        "busnkjixjfspfonrtkih.supabase.co",
    ]
}

struct ContentView: View {
    @StateObject private var model = WebModel()

    var body: some View {
        ZStack {
            Color(red: 0.984, green: 0.980, blue: 0.965).ignoresSafeArea()
            WebView(model: model)
                .ignoresSafeArea(edges: .bottom)
            if model.failed {
                OfflineView { model.reload() }
            } else if model.loading && !model.loadedOnce {
                ProgressView()
                    .controlSize(.large)
            }
        }
    }
}

private struct OfflineView: View {
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text("Bright Bulb can't connect")
                .font(.headline)
            Text("Check your internet connection and try again.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try again", action: retry)
                .buttonStyle(.borderedProminent)
                .tint(.black)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.984, green: 0.980, blue: 0.965))
    }
}

@MainActor
final class WebModel: ObservableObject {
    @Published var loading = true
    @Published var loadedOnce = false
    @Published var failed = false
    weak var webView: WKWebView?

    func reload() {
        failed = false
        loading = true
        if let webView, webView.url != nil {
            webView.reload()
        } else {
            webView?.load(URLRequest(url: Site.home))
        }
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var model: WebModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        // The page is told it is inside the app (it then offers email sign-in only: Google refuses to sign anyone
        // in from an app's web view), and window.print(), which does nothing in a web view, is handed to iOS's
        // own print sheet so the QR posters can be printed.
        let bridge = "window.__hbApp = 1; window.print = function () { try { window.webkit.messageHandlers.hbPrint.postMessage('print'); } catch (e) {} };"
        config.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(context.coordinator, name: "hbPrint")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.984, green: 0.980, blue: 0.965, alpha: 1)
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic

        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulledToRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        model.webView = webView
        webView.load(URLRequest(url: Site.home))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: WebModel

        init(model: WebModel) { self.model = model }

        @objc func pulledToRefresh(_ sender: UIRefreshControl) {
            model.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { sender.endRefreshing() }
        }

        // MARK: Printing

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            // only the app's own page, in the main frame, may open the print sheet
            guard message.name == "hbPrint", message.frameInfo.isMainFrame,
                  let host = message.frameInfo.request.url?.host?.lowercased(), Site.inAppHosts.contains(host),
                  let webView = model.webView else { return }
            let info = UIPrintInfo(dictionary: nil)
            info.outputType = .general
            info.jobName = webView.title ?? "Bright Bulb"
            let printer = UIPrintInteractionController.shared
            printer.printInfo = info
            printer.printFormatter = webView.viewPrintFormatter()
            printer.present(animated: true, completionHandler: nil)
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "about" || scheme == "blob" || scheme == "data" { return decisionHandler(.allow) }
            if scheme == "http" || scheme == "https" {
                let host = url.host?.lowercased() ?? ""
                if Site.inAppHosts.contains(host) || navigationAction.targetFrame?.isMainFrame == false {
                    return decisionHandler(.allow)
                }
            }
            // Outside links, email, phone and maps open in the right app.
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            model.loading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.loading = false
            model.loadedOnce = true
            model.failed = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }

        private func handle(_ error: Error) {
            model.loading = false
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            if !model.loadedOnce || nsError.domain == NSURLErrorDomain { model.failed = true }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        // MARK: Windows and dialogs

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                let host = url.host?.lowercased() ?? ""
                if Site.inAppHosts.contains(host) {
                    webView.load(navigationAction.request)
                } else {
                    UIApplication.shared.open(url)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            present(alert, from: webView, fallback: completionHandler)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            present(alert, from: webView) { completionHandler(false) }
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(alert.textFields?.first?.text) })
            present(alert, from: webView) { completionHandler(nil) }
        }

        private func present(_ alert: UIAlertController, from webView: WKWebView, fallback: @escaping () -> Void) {
            guard var top = webView.window?.rootViewController else { return fallback() }
            while let next = top.presentedViewController { top = next }
            top.present(alert, animated: true)
        }
    }
}
