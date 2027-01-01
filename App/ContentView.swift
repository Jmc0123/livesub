import SwiftUI
import Translation

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var downloadRequest: TranslationSession.Configuration?
    @State private var showingLog = false
    @State private var watching = false
    @State private var confirmingLogout = false
    @State private var loggedOut = false
    @State private var words = ""
    @FocusState private var editingWords: Bool
    @Environment(\.scenePhase) private var scenePhase

    private var ui: AppLanguage { model.settings.interface }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Outside the Form on purpose: a scrolled-away row is removed, and PiP needs this view on screen.
                CaptionPreview(pip: model.pip)
                    .aspectRatio(model.settings.canvas, contentMode: .fit)
                    // Limits the height to 260 through the width. A maxHeight would leave empty space around low shapes.
                    .frame(maxWidth: 260 * model.settings.canvas.width / model.settings.canvas.height)
                Form {
                    startSection
                    statusSection
                    settingsSection
                }
            }
            .navigationTitle("LiveSub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // Shows the language it switches to, written in that language.
                    Button(ui("EN", "中文")) { model.settings.interface = ui.other }
                        .accessibilityLabel(ui("Switch to English", "切换成中文"))
                    if ExpiryBadge.isAvailable { ExpiryBadge(ui: ui) }
                    Button(ui("日志", "Log"), systemImage: "doc.text") { showingLog = true }
                }
            }
            .onChange(of: watching) { if watching { loggedOut = false } }
            .fullScreenCover(isPresented: $watching) { WatchView(model: model) }
            #if DEBUG
            .onAppear { if ProcessInfo.processInfo.environment["WATCH"] != nil { watching = true } }
            #endif
            .sheet(isPresented: $showingLog) { DebugLogView(log: model.log, ui: ui) }
        }
        .onChange(of: scenePhase) { if scenePhase == .active { model.becameActive() } }
        .translationTask(downloadRequest) { session in
            do {
                try await session.prepareTranslation()
            } catch {
                model.log.add("translation download failed: \(error)")
            }
            await model.refreshTranslationStatus()
            downloadRequest = nil // so the button can ask again after a cancelled download
        }
    }

    private var startSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(ui("1. 视频讲什么语言？", "1. Which language is spoken?")).font(.headline)
                Picker(ui("视频语言", "Spoken language"), selection: $model.settings.language) {
                    ForEach(SpokenLanguage.allCases) { Text(ui($0.label)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(ui("2. 开始翻译", "2. Start the captions")).font(.headline)
                HStack(spacing: 10) {
                    Button { model.toggleCaptions() } label: { mainLabel }
                        .buttonStyle(.plain)
                    if !model.canCaptureDirectly {
                        SystemBroadcastButton(starter: model.starter)
                            .frame(width: 56, height: 56)
                            .offset(x: -5, y: -5) // the system draws its icon 5 points off centre
                            .background(Color(white: 0.88), in: .rect(cornerRadius: 14)) // the icon is always black
                    }
                }
                captureHelp.font(.footnote).foregroundStyle(.secondary)
            }
            Text(ui("3. 打开 Twitch、YouTube 或其他视频", "3. Play your video in Twitch, YouTube or another app")).font(.headline)
            Button(ui("或者在 LiveSub 里面看", "Or watch inside LiveSub"), systemImage: "play.rectangle") {
                watching = true
            }
        } header: {
            Text(ui("开始", "Start"))
        }
    }

    private var mainLabel: BigLabel {
        if !model.capturing {
            BigLabel(title: ui("开始翻译", "Start captions"), symbol: "captions.bubble", color: .blue)
        } else if model.pipActive || !model.pip.isSupported {
            BigLabel(title: ui("正在翻译（点这里停止）", "Captions on (tap to stop)"), symbol: "checkmark.circle.fill", color: .green)
        } else {
            BigLabel(title: ui("重新打开小窗", "Reopen the window"), symbol: "pip.enter", color: .orange)
        }
    }

    @ViewBuilder private var captureHelp: some View {
        if let code = model.directProblem {
            Text(ui("没有成功（代码 \(code)），请再按一次。", "That did not work (code \(code)). Please tap again."))
                .foregroundStyle(.orange)
        } else if model.canCaptureDirectly {
            Text(ui(
                "小窗会自动打开，再在弹出的窗口里选择分享整个屏幕。画面不会传出去，LiveSub 只读取声音。",
                "The window opens by itself. Then choose to share the whole screen in the dialog. LiveSub only reads the sound, and nothing leaves this device."))
        } else {
            Text(ui(
                "小窗会自动打开，再在弹出的窗口里点“开始直播”，然后点旁边空白处关掉。画面不会传出去，LiveSub 只读取声音。",
                "The window opens by itself. Then tap Start Broadcast in the dialog, and tap outside it. LiveSub only reads the sound, and nothing leaves this device."))
            Text(ui(
                "没有弹出窗口？点右边的小图标，或打开控制中心，长按屏幕录制按钮，选 LiveSub。",
                "No dialog? Tap the small icon on the right. Or open Control Center, hold the screen recording button and choose LiveSub."))
        }
    }

    private var statusSection: some View {
        Section(ui("状态", "Status")) {
            LabeledContent(ui("录屏", "Capture"), value: recordingState)
            LabeledContent(ui("声音", "Sound"), value: model.receivingAudio ? ui("接收中", "Receiving") : ui("没有声音", "None"))
            LabeledContent(ui("\(spoken.label.chinese)识别", "\(spoken.label.english) recognition"), value: ui(model.speechState))
            LabeledContent(ui("翻译成\(spoken.other.label.chinese)", "Translation to \(spoken.other.label.english)")) {
                switch model.translationStatus {
                case .installed: Text(ui("已就绪", "Ready"))
                case .supported: Button(ui("下载语言包", "Download language")) { requestDownload() }
                case .unsupported: Text(ui("不支持", "Not supported"))
                default: Text(ui("检查中…", "Checking…"))
                }
            }
            LabeledContent(ui("识别延迟", "Recognition delay"), value: format(model.speechLatency))
            LabeledContent(ui("翻译用时", "Translation time"), value: format(model.translationTime))
        }
    }

    private var spoken: SpokenLanguage { model.settings.language }

    private var recordingState: String {
        if model.portTaken { return ui(
            "连接被其他 App 占用。请停止录屏，关掉其他 App 再试",
            "Another app is using the connection. Stop recording, close other apps and try again") }
        if model.capturing { return ui("已连接", "Connected") }
        return model.screenRecorded
            ? ui("正在录屏，但没有连上 LiveSub", "Recording, but not connected to LiveSub")
            : ui("未开始", "Not started")
    }

    private var settingsSection: some View {
        Section {
            Picker(ui("窗口形状", "Window shape"), selection: $model.settings.shape) {
                ForEach(CaptionSettings.Shape.allCases) { Text(ui($0.label)).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle(ui("只显示翻译", "Translation only"), isOn: $model.settings.translationOnly)
            LabeledContent(ui("字体大小", "Font size")) {
                Slider(value: $model.settings.fontSize, in: 36...110, step: 2)
            }
            Picker(ui("识别方式", "Recognition"), selection: $model.settings.recognition) {
                ForEach(CaptionSettings.Recognition.allCases) { Text(ui($0.label)).tag($0) }
            }
            if model.settings.recognition == .vocabulary {
                TextField(ui("加自己的词，用逗号隔开", "Your own words, separated by commas"), text: $words)
                    .autocorrectionDisabled()
                    .focused($editingWords)
                    .onAppear { words = model.settings.customWords }
                    .onSubmit { model.settings.customWords = words }
                    // Applied when editing ends, because every change restarts the recogniser.
                    .onChange(of: editingWords) { if !editingWords { model.settings.customWords = words } }
            }
            if model.hasAppleIntelligence {
                Toggle(ui("高质量翻译", "High-quality translation"), isOn: $model.settings.highFidelity)
            }
            Button(
                loggedOut ? ui("已清除网站登录", "Website logins cleared") : ui("清除网站登录", "Clear website logins"),
                role: .destructive
            ) { confirmingLogout = true }
                .disabled(loggedOut)
                .confirmationDialog(
                    ui("退出 LiveSub 里登录过的所有网站？", "Log out of every website inside LiveSub?"),
                    isPresented: $confirmingLogout, titleVisibility: .visible
                ) {
                    Button(ui("清除", "Clear"), role: .destructive) {
                        Task {
                            await WatchPage.clearLogins()
                            loggedOut = true
                        }
                    }
                } message: {
                    Text(ui("Safari 和其他 app 的登录不受影响。", "Logins in Safari and other apps stay."))
                }
        } header: {
            Text(ui("设置", "Settings"))
        } footer: {
            Text(ui(
                "超细每种语言只显示一行，最不占画面。只显示翻译会让小窗再矮大约一半，适合讲话清楚的视频。识别方式：快速出字最快，准确会慢一点、错字少一点，词库认得主播和游戏用语（只用于英文）。",
                "Thin shows one line per language and covers the least of the picture. Translation only makes the window about half as high, and suits clear speech. Recognition: Fast shows words soonest, Accurate is a little slower with fewer mistakes, and Word list knows streamer and game terms (English only)."))
        }
    }

    private func requestDownload() {
        downloadRequest = .init(
            source: model.settings.language.translationLanguage,
            target: model.settings.language.other.translationLanguage,
            preferredStrategy: TranslationEngine.strategy(highFidelity: model.settings.highFidelity))
    }

    private func format(_ seconds: Double?) -> String {
        seconds.map { String(format: ui("%.2f 秒", "%.2f s"), $0) } ?? "-"
    }
}

private struct CaptionPreview: UIViewRepresentable {
    let pip: CaptionPiP
    func makeUIView(context: Context) -> CaptionLayerView { pip.view }
    func updateUIView(_ view: CaptionLayerView, context: Context) {}
}

private struct BigLabel: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.title3.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(color, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
    }
}

private struct DebugLogView: View {
    let log: DebugLog
    let ui: AppLanguage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(log.lines.joined(separator: "\n"))
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .defaultScrollAnchor(.bottom)
            .navigationTitle(ui("日志", "Log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("关闭", "Close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: log.fileURL) }
            }
        }
    }
}
