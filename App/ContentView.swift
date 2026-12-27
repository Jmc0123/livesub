import SwiftUI
import Translation

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var downloadRequest: TranslationSession.Configuration?
    @State private var showingLog = false

    private var ui: AppLanguage { model.settings.interface }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Outside the Form on purpose: a scrolled-away row is removed, and PiP needs this view on screen.
                CaptionPreview(pip: model.pip)
                    .aspectRatio(model.settings.shape.canvas, contentMode: .fit)
                    // Limits the height to 260 through the width. A maxHeight would leave empty space around low shapes.
                    .frame(maxWidth: 260 * model.settings.shape.canvas.width / model.settings.shape.canvas.height)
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
            .sheet(isPresented: $showingLog) { DebugLogView(log: model.log, ui: ui) }
        }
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
                Text(ui("2. 打开字幕小窗", "2. Open the caption window")).font(.headline)
                Button { model.toggleWindow() } label: {
                    BigLabel(
                        title: model.pipActive
                            ? ui("小窗已打开（点这里关闭）", "Window open (tap to close)")
                            : ui("打开小窗", "Open window"),
                        symbol: model.pipActive ? "checkmark.circle.fill" : "pip.enter",
                        color: model.pipActive ? .green : .blue)
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(ui("3. 开始抓取声音", "3. Capture the sound")).font(.headline)
                HStack(spacing: 10) {
                    Button { model.startCapture() } label: {
                        BigLabel(
                            title: model.capturing
                                ? ui("正在抓取（点这里停止）", "Capturing (tap to stop)")
                                : ui("开始抓取", "Start capturing"),
                            symbol: model.capturing ? "checkmark.circle.fill" : "record.circle",
                            color: model.capturing ? .green : .red)
                    }
                    .buttonStyle(.plain)
                    if !model.usesDirectCapture {
                        SystemBroadcastButton(starter: model.starter)
                            .frame(width: 56, height: 56)
                            .offset(x: -5, y: -5) // the system draws its icon 5 points off centre
                            .background(Color(white: 0.88), in: .rect(cornerRadius: 14)) // the icon is always black
                    }
                }
                captureHelp.font(.footnote).foregroundStyle(.secondary)
            }
            if model.canCaptureDirectly {
                Toggle(isOn: $model.settings.directCapture) {
                    Text(ui("新的抓取方式（试用）", "New capture method (trial)"))
                    Text(ui(
                        "iOS 27 的新方式，目标是不用等 3 秒倒数。用不了就关掉，回到原来的方式。",
                        "Uses iOS 27's own capture to avoid the 3-second countdown. If it does not work, turn it off."))
                }
                .disabled(model.capturing)
            }
            Text(ui("4. 打开 Twitch、YouTube 或其他视频", "4. Play your video in Twitch, YouTube or another app")).font(.headline)
        } header: {
            Text(ui("开始", "Start"))
        }
    }

    @ViewBuilder private var captureHelp: some View {
        if let code = model.directProblem {
            Text(ui(
                "新的抓取方式没有成功（代码 \(code)）。请关掉下面的开关，用原来的方式。",
                "The new capture method failed (code \(code)). Turn off the switch below to use the old one."))
                .foregroundStyle(.orange)
        } else if model.usesDirectCapture {
            Text(ui(
                "在弹出的窗口里选择分享整个屏幕。画面不会传出去，LiveSub 只读取声音。",
                "In the dialog, choose to share the whole screen. LiveSub only reads the sound, and nothing leaves this device."))
        } else {
            Text(ui(
                "弹出窗口后点“开始直播”，再点旁边空白处关掉。画面不会传出去，LiveSub 只读取声音。",
                "Tap Start Broadcast in the dialog, then tap outside it. LiveSub only reads the sound, and nothing leaves this device."))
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
            LabeledContent(ui("字体大小", "Font size")) {
                Slider(value: $model.settings.fontSize, in: 36...110, step: 2)
            }
            Toggle(ui("透明背景（试用）", "Clear background (trial)"), isOn: $model.settings.clearBackground)
            Toggle(ui("快速识别", "Fast recognition"), isOn: $model.settings.fastRecognition)
            Toggle(ui("高质量翻译", "High-quality translation"), isOn: $model.settings.highFidelity)
        } header: {
            Text(ui("设置", "Settings"))
        } footer: {
            Text(ui(
                "超细每种语言只显示一行，最不占画面。透明背景取决于 iOS，小窗可能仍然是黑底。快速识别出字更快，但会多一些错字。高质量翻译需要支持 Apple Intelligence 的设备，速度较慢。",
                "Thin shows one line per language and covers the least of the picture. iOS decides about the clear background, so the window may stay black. Fast recognition shows words sooner, with a few more mistakes. High-quality translation needs Apple Intelligence and is slower."))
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
