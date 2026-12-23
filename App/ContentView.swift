import ReplayKit
import SwiftUI
import Translation

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var downloadRequest: TranslationSession.Configuration?
    @State private var showingLog = false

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
            .toolbar { Button("日志", systemImage: "doc.text") { showingLog = true } }
            .sheet(isPresented: $showingLog) { DebugLogView(log: model.log) }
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
                Text("1. 视频讲什么语言？").font(.headline)
                Picker("视频语言", selection: $model.settings.language) {
                    ForEach(SpokenLanguage.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("2. 打开字幕小窗").font(.headline)
                Button { model.toggleWindow() } label: {
                    BigLabel(
                        title: model.pipActive ? "小窗已打开（点这里关闭）" : "打开小窗",
                        symbol: model.pipActive ? "checkmark.circle.fill" : "pip.enter",
                        color: model.pipActive ? .green : .blue)
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("3. 开始抓取声音").font(.headline)
                BigLabel(
                    title: model.capturing ? "正在抓取（点这里停止）" : "开始抓取",
                    symbol: model.capturing ? "checkmark.circle.fill" : "record.circle",
                    color: model.capturing ? .green : .red)
                    // The invisible system button covers the whole label, so any tap on it works.
                    .overlay { BroadcastButton().opacity(0.02) }
                    .accessibilityElement(children: .contain)
                Text("弹出窗口后点“开始直播”，再点旁边空白处关掉。画面不会传出去，LiveSub 只读取声音。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("4. 打开 Twitch、YouTube 或其他视频").font(.headline)
        } header: {
            Text("开始")
        }
    }

    private var statusSection: some View {
        Section("状态") {
            LabeledContent("声音", value: model.receivingAudio ? "接收中" : "没有声音")
            LabeledContent("\(model.settings.language.label)识别", value: model.speechState)
            LabeledContent("翻译成\(model.settings.language.other.label)") {
                switch model.translationStatus {
                case .installed: Text("已就绪")
                case .supported: Button("下载语言包") { requestDownload() }
                case .unsupported: Text("不支持")
                default: Text("检查中…")
                }
            }
            LabeledContent("识别延迟", value: format(model.speechLatency))
            LabeledContent("翻译用时", value: format(model.translationTime))
        }
    }

    private var settingsSection: some View {
        Section {
            Picker("窗口形状", selection: $model.settings.shape) {
                ForEach(CaptionSettings.Shape.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("字体大小") {
                Slider(value: $model.settings.fontSize, in: 36...110, step: 2)
            }
            Toggle("快速识别", isOn: $model.settings.fastRecognition)
            Toggle("高质量翻译", isOn: $model.settings.highFidelity)
        } header: {
            Text("设置")
        } footer: {
            Text("超细每种语言只显示一行，最不占画面。快速识别出字更快，但会多一些错字。高质量翻译需要支持 Apple Intelligence 的设备，速度较慢。")
        }
    }

    private func requestDownload() {
        downloadRequest = .init(
            source: model.settings.language.translationLanguage,
            target: model.settings.language.other.translationLanguage,
            preferredStrategy: TranslationEngine.strategy(highFidelity: model.settings.highFidelity))
    }

    private func format(_ seconds: Double?) -> String {
        seconds.map { String(format: "%.2f 秒", $0) } ?? "-"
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
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(color, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
    }
}

/// The system's own button is a small icon. This stretches its tap area over the whole view.
private final class WideBroadcastPicker: RPSystemBroadcastPickerView {
    override func layoutSubviews() {
        super.layoutSubviews()
        for case let button as UIButton in subviews { button.frame = bounds }
    }
}

/// iOS only allows a screen broadcast to start from this system button.
private struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = WideBroadcastPicker(frame: CGRect(x: 0, y: 0, width: 300, height: 56))
        picker.showsMicrophoneButton = false
        picker.preferredExtension = Self.extensionID
        return picker
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}

    /// Read at run time because sideloading tools change bundle identifiers.
    private static let extensionID: String? = {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        return items.first { $0.pathExtension == "appex" }.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }()
}

private struct DebugLogView: View {
    let log: DebugLog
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
            .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: log.fileURL) }
            }
        }
    }
}
