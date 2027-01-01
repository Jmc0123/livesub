import SwiftUI
import WebKit

/// Trial: plays the video inside LiveSub, where captions can sit anywhere and need no black box.
struct WatchView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var site = Site.twitch
    /// Distance from the bottom, as the user dragged it.
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero

    enum Site: String, CaseIterable, Identifiable {
        case twitch = "Twitch", youtube = "YouTube", bilibili = "Bilibili"

        var id: Self { self }
        var url: URL {
            switch self {
            case .twitch: URL(string: "https://www.twitch.tv")!
            case .youtube: URL(string: "https://www.youtube.com")!
            case .bilibili: URL(string: "https://www.bilibili.com")!
            }
        }
    }

    private var ui: AppLanguage { model.settings.interface }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(ui("关闭", "Close")) { dismiss() }
                Picker(ui("网站", "Site"), selection: $site) {
                    ForEach(Site.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
                Spacer(minLength: 0)
                Button(model.capturing ? ui("停止", "Stop") : ui("开始翻译", "Start captions")) {
                    model.toggleCapture()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(8)
            WebPage(url: site.url, onEvent: model.log.add)
                .overlay(alignment: .bottom) { captions }
        }
    }

    private var captions: some View {
        VStack(spacing: 4) {
            if !model.settings.translationOnly {
                Text(model.caption.source).foregroundStyle(.white).lineLimit(1).truncationMode(.head)
            }
            Text(model.caption.translation).foregroundStyle(.yellow).lineLimit(1).truncationMode(.head)
        }
        .font(.title2.weight(.semibold))
        .shadow(color: .black, radius: 2)
        .shadow(color: .black, radius: 2)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .offset(x: offset.width + drag.width, y: offset.height + drag.height)
        .gesture(DragGesture()
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { offset.width += $0.translation.width; offset.height += $0.translation.height })
        .padding(.bottom, 24)
    }
}

private struct WebPage: UIViewRepresentable {
    let url: URL
    let onEvent: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // Its window would hide the captions.
        configuration.allowsPictureInPictureMediaPlayback = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = true
        view.uiDelegate = context.coordinator
        view.navigationDelegate = context.coordinator
        context.coordinator.onEvent = onEvent
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        // Only when the site was switched, not on every caption.
        guard context.coordinator.opened != url else { return }
        context.coordinator.opened = url
        view.load(URLRequest(url: url))
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil) // stops the sound
    }

    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
        var opened: URL?
        var onEvent: (String) -> Void = { _ in }

        /// Links that ask for a new window open in this one.
        func webView(
            _ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            view.load(action.request)
            return nil
        }

        // The log gets the host only, never which video is watched.
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            onEvent("watch: loaded \(view.url?.host() ?? "-")")
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            onEvent("watch: page failed, code \((error as NSError).code)")
        }
    }
}
