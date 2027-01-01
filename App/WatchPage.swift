import SwiftUI
import WebKit

/// The web page that plays the video, and what the buttons can do with it.
@MainActor @Observable
final class WatchPage: NSObject {
    enum Site: String, CaseIterable, Identifiable {
        case twitch = "Twitch", youtube = "YouTube", bilibili = "Bilibili"

        var id: Self { self }
        private var domain: String { rawValue.lowercased() + (self == .twitch ? ".tv" : ".com") }

        init?(host: String) {
            guard let site = Self.allCases.first(where: { host == $0.domain || host.hasSuffix("." + $0.domain) })
            else { return nil }
            self = site
        }

        var url: URL {
            switch self {
            case .twitch: URL(string: "https://www.twitch.tv")!
            case .youtube: URL(string: "https://www.youtube.com")!
            case .bilibili: URL(string: "https://www.bilibili.com")!
            }
        }
    }

    /// The video covers the whole page.
    private(set) var filled = false
    private(set) var loading = false
    private(set) var failed = false
    /// The site that is really open, so a fake login page can be noticed.
    private(set) var host = ""
    private(set) var secure = false
    /// Follows the page that is really open. Nothing on a login page of another company.
    var openSite: Site? { Site(host: host) }
    /// Counts taps on the page, which bring the hidden buttons back.
    private(set) var taps = 0

    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private let onEvent: (String) -> Void
    @ObservationIgnored private var site = Site.twitch

    init(onEvent: @escaping (String) -> Void) {
        self.onEvent = onEvent
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = Self.browserName
        // Its window would replace the caption window.
        configuration.allowsPictureInPictureMediaPlayback = false
        if let url = Bundle.main.url(forResource: "FillPage", withExtension: "js"),
           let script = try? String(contentsOf: url, encoding: .utf8) {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            onEvent("watch: FillPage.js is missing")
        }
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "fill")
        view.allowsBackForwardNavigationGestures = true
        view.uiDelegate = self
        view.navigationDelegate = self
        // Left opaque: drawing a transparent page over the black behind it makes scrolling heavier.
        view.backgroundColor = .black
        view.underPageBackgroundColor = .black
        view.scrollView.contentInsetAdjustmentBehavior = .never
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    /// The end of Safari's own description. A web view leaves the version out, and Bilibili then
    /// takes it for an outdated browser and shows a download page instead of the site.
    private static var browserName: String {
        let version = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0"
        // An iPad asks for desktop pages and describes itself as a Mac, a phone does not.
        return UIDevice.current.userInterfaceIdiom == .pad
            ? "\(version) Safari/605.1.15" : "\(version) Mobile/15E148 Safari/604.1"
    }

    func open(_ site: Site) {
        self.site = site
        view.load(URLRequest(url: site.url))
    }

    func back() { view.goBack() }

    func retry() {
        if view.url == nil { open(site) } else { view.reload() }
    }

    func toggleFill() { view.evaluateJavaScript("window.liveSubFill && window.liveSubFill()") }

    /// Logs out of every site and removes everything they stored.
    static func clearLogins() async {
        await WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Stops the sound when the page closes.
    func close() {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    #if DEBUG
    /// Opens a real page and logs where it ended up, to notice a site that turns this browser away.
    func openTestPage(_ url: URL) {
        view.load(URLRequest(url: url))
        Task {
            // A simulator that just started can need a minute for its first page.
            for _ in 0..<90 where host.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            try? await Task.sleep(for: .seconds(12))
            let agent = try? await view.evaluateJavaScript("navigator.userAgent") as? String
            onEvent("watch: test page \(view.url?.absoluteString ?? "-") as \(agent ?? "-")")
            // Full screen of the whole page, as YouTube asks for it, and back.
            let size = "(() => { const v = document.querySelector('video'); return v ? v.clientWidth + 'x' + v.clientHeight : 'none' })()"
            for action in ["document.documentElement.requestFullscreen()", "document.exitFullscreen()"] {
                _ = try? await view.evaluateJavaScript(action + "; 0")
                try? await Task.sleep(for: .seconds(4))
                let video = try? await view.evaluateJavaScript(size) as? String
                onEvent("watch: \(action) page \(Int(view.bounds.width))x\(Int(view.bounds.height)) video \(video ?? "-")")
            }
        }
    }

    /// A still picture in place of a live video, so a test shows the same thing every time.
    func openTestVideo() {
        let picture = "%3Csvg xmlns='http://www.w3.org/2000/svg' width='1600' height='900'%3E"
            + "%3Crect width='1600' height='900' fill='%2387b5d6'/%3E%3Crect y='450' width='800' height='450' fill='%23fff4d6'/%3E"
            + "%3Crect x='800' y='450' width='800' height='450' fill='%23334a3a'/%3E%3C/svg%3E"
        view.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><body style="margin:0;background:#fff">
            <p>A page with a video</p><div style="transform:scale(1)"><video style="width:600px;height:338px"
            poster="data:image/svg+xml,\(picture)"></video></div>
            """, baseURL: nil)
        Task {
            try? await Task.sleep(for: .seconds(3))
            toggleFill()
        }
    }
    #endif

    @objc private func tapped() { taps += 1 }

    private func setFilled(_ value: Bool) {
        filled = value
        // A page that is zoomed in or moved would show only a part of the video, with no way back.
        if value { view.scrollView.setZoomScale(view.scrollView.minimumZoomScale, animated: false) }
        view.scrollView.isScrollEnabled = !value
        view.scrollView.pinchGestureRecognizer?.isEnabled = !value
    }

    fileprivate func fillChanged(_ value: Bool) {
        setFilled(value)
        onEvent("watch: video \(value ? "enlarged" : "back in the page")")
    }

    /// The configuration keeps its handlers alive, which would keep the page playing after it is closed.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var page: WatchPage?
        init(_ page: WatchPage) { self.page = page }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let value = message.body as? Bool else { return }
            page?.fillChanged(value)
        }
    }
}

extension WatchPage: WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    /// Links that ask for a new window open in this one.
    func webView(
        _ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        view.load(action.request)
        return nil
    }

    /// Sites try to open their own app, where these captions cannot follow.
    func webView(
        _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        failed = false
    }

    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        setFilled(false)
        host = view.url?.host() ?? ""
        secure = view.url?.scheme == "https"
    }

    // The log gets the host only, never which video is watched.
    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        onEvent("watch: loaded \(view.url?.host() ?? "-")")
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        ended(error)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        ended(error)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        onEvent("watch: page process ended, reloading")
        setFilled(false)
        view.reload()
    }

    private func ended(_ error: any Error) {
        let code = (error as NSError).code
        // A newer page replaced this one (-999), or the link was for the site's own app (102).
        guard code != NSURLErrorCancelled else { return }
        loading = false
        guard code != 102 else { return }
        failed = true
        onEvent("watch: page failed, code \(code)")
    }
}

struct WatchPageView: UIViewRepresentable {
    let page: WatchPage
    func makeUIView(context: Context) -> WKWebView { page.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
