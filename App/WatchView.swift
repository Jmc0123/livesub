import SwiftUI

/// Plays the video inside LiveSub, where captions can sit anywhere and need no black box.
/// The look is described in docs/design-watch-page.md.
struct WatchView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height
    @State private var page: WatchPage
    @State private var site = WatchPage.Site.twitch
    @State private var barShown = true
    @GestureState private var drag = CGSize.zero

    private static let barColor = Color(red: 0.106, green: 0.145, blue: 0.169)
    private static let yellow = Color(red: 1, green: 0.824, blue: 0.122)

    init(model: AppModel) {
        self.model = model
        _page = State(initialValue: WatchPage(onEvent: model.log.add))
    }

    private var ui: AppLanguage { model.settings.interface }
    private var below: Bool { model.settings.watchLayout == .below }
    /// The bar may hide only when the video is enlarged, and in the layout below only on a low screen.
    private var barFloats: Bool { page.filled && (!below || height == .compact) }

    var body: some View {
        VStack(spacing: 0) {
            if !barFloats { bar }
            // The page keeps its place in this stack in both layouts. Otherwise a switch would reload the video.
            WatchPageView(page: page)
                .overlay { if page.failed { failure } }
                .overlay { if !below { floatingCaptions } }
                .overlay(alignment: .top) { if barFloats && barShown { bar.transition(.opacity) } }
            if below { captionStrip }
        }
        .background(.black)
        .ignoresSafeArea(.container, edges: page.filled ? .all : .bottom)
        .statusBarHidden(page.filled)
        .persistentSystemOverlays(page.filled ? .hidden : .automatic)
        .animation(.easeOut(duration: 0.2), value: barShown)
        .onAppear(perform: appeared)
        .onDisappear { page.close() }
        .onChange(of: site) { page.open(site) }
        // Starts again at every tap, so the bar stays while it is being used.
        .task(id: [page.taps, page.filled ? 1 : 0]) {
            barShown = true
            guard page.filled else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { barShown = false }
        }
    }

    private func appeared() {
        model.watchOpened()
        #if DEBUG
        if let layout = ProcessInfo.processInfo.environment["WATCH"].flatMap(CaptionSettings.WatchLayout.init) {
            model.settings.watchLayout = layout
            model.settings.translationOnly = false
            return page.openTestVideo()
        }
        if let url = ProcessInfo.processInfo.environment["WATCH_URL"].flatMap(URL.init) {
            return page.openTestPage(url)
        }
        #endif
        page.open(site)
    }

    // MARK: - Bar

    private var bar: some View {
        VStack(spacing: 6) {
            // As many words as fit: a large screen, a tablet held upright, a phone.
            ViewThatFits(in: .horizontal) {
                barRow(sitesOpen: true, layoutOpen: true)
                barRow(sitesOpen: false, layoutOpen: true)
                barRow(sitesOpen: false, layoutOpen: false)
            }
            if !page.filled && !page.host.isEmpty {
                Label(page.host, systemImage: page.secure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(page.secure ? Color.white.opacity(0.75) : Self.yellow)
                    // The end of a name says who owns it, so a long one loses its start.
                    .lineLimit(1)
                    .truncationMode(.head)
                    .accessibilityLabel(page.secure
                        ? ui("安全连接，网站 \(page.host)", "Secure connection to \(page.host)")
                        : ui("连接不安全，网站 \(page.host)", "Connection to \(page.host) is not secure"))
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Self.yellow) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Self.barColor)
        .environment(\.colorScheme, .dark)
    }

    private var problem: String? {
        if let code = model.directProblem {
            return ui("没能开始抓取（错误 \(code)），请再按一次。", "Capture did not start (error \(code)). Tap the button again.")
        }
        if model.translationStatus == .supported {
            return ui("还没下载翻译语言包，请先关闭这一页，在首页下载。",
                      "The translation language is not downloaded. Close this page and download it first.")
        }
        return nil
    }

    private func barRow(sitesOpen: Bool, layoutOpen: Bool) -> some View {
        HStack(spacing: layoutOpen ? 14 : 4) {
            icon("xmark", ui("关闭", "Close")) { dismiss() }
            icon("chevron.backward", ui("上一页", "Back")) { page.back() }
            if sitesOpen {
                sitePicker.pickerStyle(.segmented).frame(width: 250)
            } else {
                sitePicker.pickerStyle(.menu).tint(.white)
            }
            if page.loading { ProgressView() }
            Spacer(minLength: 0)
            if layoutOpen {
                layoutPicker.pickerStyle(.segmented).frame(width: 190)
            } else {
                icon(below ? "rectangle.bottomthird.inset.filled" : "rectangle.inset.filled",
                     ui("切换字幕位置", "Move the captions")) {
                    model.settings.watchLayout = below ? .onVideo : .below
                }
            }
            icon("textformat.size.smaller", ui("字小一点", "Smaller text")) { resize(-2) }
            icon("textformat.size.larger", ui("字大一点", "Larger text")) { resize(2) }
            icon(page.filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                 page.filled ? ui("缩小视频", "Shrink video") : ui("放大视频", "Enlarge video")) { page.toggleFill() }
            Button {
                model.toggleCapture()
            } label: {
                Text(layoutOpen ? startLabel : model.capturing ? ui("停止", "Stop") : ui("翻译", "Start")).lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(startLabel)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var startLabel: String {
        model.capturing ? ui("停止翻译", "Stop captions") : ui("开始翻译", "Start captions")
    }

    private var sitePicker: some View {
        Picker(ui("网站", "Site"), selection: $site) {
            ForEach(WatchPage.Site.allCases) { Text($0.rawValue).tag($0) }
        }
    }

    private var layoutPicker: some View {
        Picker(ui("字幕位置", "Caption position"), selection: $model.settings.watchLayout) {
            Text(ui("画面上", "On video")).tag(CaptionSettings.WatchLayout.onVideo)
            Text(ui("画面下", "Below")).tag(CaptionSettings.WatchLayout.below)
        }
    }

    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).frame(width: 36, height: 40).contentShape(.rect)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    private func resize(_ step: Double) {
        model.settings.watchFontSize = min(44, max(14, model.settings.watchFontSize + step))
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Text(ui("网页打不开，请检查网络。", "The page did not open. Check the connection."))
            Button(ui("再试一次", "Try again")) { page.retry() }.buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }

    // MARK: - Captions

    private func lines(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            if !model.settings.translationOnly {
                Text(model.caption.source).foregroundStyle(.white)
            }
            Text(model.caption.translation).foregroundStyle(Self.yellow)
        }
        .font(.system(size: model.settings.watchFontSize, weight: .semibold))
        // The newest words are at the end, so a long line loses its start.
        .lineLimit(1)
        .truncationMode(.head)
    }

    private var floatingCaptions: some View {
        GeometryReader { area in
            let place = self.place(in: area.size)
            lines(.center)
                // Several tight shadows make an outline that stays readable on a bright picture.
                .shadow(color: .black, radius: 1)
                .shadow(color: .black, radius: 1)
                .shadow(color: .black, radius: 3)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .contentShape(.rect)
                .frame(maxWidth: 2 * min(place.x, area.size.width - place.x))
                .position(place)
                .gesture(DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let end = self.place(in: area.size, moved: value.translation)
                        model.settings.watchPlace = CGPoint(x: end.x / area.size.width, y: end.y / area.size.height)
                    })
        }
    }

    /// The middle of the captions. Kept far enough from the edges that they cannot get lost.
    private func place(in size: CGSize, moved: CGSize? = nil) -> CGPoint {
        let moved = moved ?? drag
        let saved = model.settings.watchPlace
        let margin = min(size.height / 2, model.settings.watchFontSize * 1.6 + 10)
        return CGPoint(
            x: min(size.width * 0.75, max(size.width * 0.25, saved.x * size.width + moved.width)),
            y: min(size.height - margin, max(margin, saved.y * size.height + moved.height)))
    }

    private var captionStrip: some View {
        lines(.leading)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            // Leaves room for the line at the bottom that leads to the home screen.
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black)
    }
}
