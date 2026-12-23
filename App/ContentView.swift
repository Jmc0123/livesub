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
                    .frame(maxHeight: 260)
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
            Button(model.pipActive ? "关闭字幕小窗" : "1. 打开字幕小窗", systemImage: "pip") {
                model.pip.toggle()
            }
            HStack {
                Label("2. 开始抓取声音", systemImage: "waveform")
                Spacer()
                BroadcastButton().frame(width: 44, height: 44)
            }
            Label("3. 打开 Twitch 看直播", systemImage: "play.tv")
        } header: {
            Text("开始")
        } footer: {
            Text("系统会显示正在录屏。LiveSub 只读取声音，画面会直接丢弃，声音不会离开这台设备。")
        }
    }

    private var statusSection: some View {
        Section("状态") {
            LabeledContent("声音", value: model.receivingAudio ? "接收中" : "没有声音")
            LabeledContent("英文识别", value: model.speechState)
            LabeledContent("中文翻译") {
                switch model.translationStatus {
                case .installed: Text("已就绪")
                case .supported: Button("下载语言包") { requestDownload() }
                case .unsupported: Text("不支持")
                default: Text("检查中…")
                }
            }
            LabeledContent("英文延迟", value: format(model.englishLatency))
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
            Text("快速识别出字更快，但会多一些错字。高质量翻译需要支持 Apple Intelligence 的设备，速度较慢。")
        }
    }

    private func requestDownload() {
        downloadRequest = .init(
            source: TranslationEngine.source, target: TranslationEngine.target,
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

/// iOS only allows a screen broadcast to start from this system button.
private struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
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
