import Foundation

/// The language being spoken. Captions show it on top, with the other language below.
enum SpokenLanguage: String, Codable, CaseIterable, Identifiable {
    case english, chinese

    var id: Self { self }
    var other: SpokenLanguage { self == .english ? .chinese : .english }
    var label: String { self == .english ? "英文" : "中文" }
    var speechLocale: Locale { Locale(identifier: self == .english ? "en-US" : "zh-CN") }
    var translationLanguage: Locale.Language {
        Locale.Language(identifier: self == .english ? "en" : "zh-Hans")
    }
    var sample: String { self == .english ? "Captions will appear here" : "字幕会显示在这里" }
    /// Goes between two phrases. Chinese does not use spaces.
    var separator: String { self == .english ? " " : "" }
}

struct CaptionSettings: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case line, slim, standard, tall

        var id: Self { self }
        var label: String {
            switch self {
            case .line: "超细"
            case .slim: "细长"
            case .standard: "标准"
            case .tall: "高"
            }
        }
        /// Canvas size in pixels. The Picture in Picture window copies this aspect ratio.
        var canvas: CGSize {
            switch self {
            // One line per language. Wider and much lower than the others.
            case .line: CGSize(width: 1440, height: 220)
            case .slim: CGSize(width: 1080, height: 320)
            case .standard: CGSize(width: 1080, height: 480)
            case .tall: CGSize(width: 1080, height: 810)
            }
        }
        /// Space above, between and below the two texts.
        var padding: Double { self == .line ? 22 : 28 }
        /// Space at the left and right. iOS rounds the window's corners, and in a low window
        /// that curve reaches far enough in to cut off the first letters.
        var sidePadding: Double { self == .line ? 68 : 44 }
    }

    var language = SpokenLanguage.english
    var shape = Shape.line
    /// Font size in canvas pixels.
    var fontSize = 56.0
    var highFidelity = false
    var fastRecognition = true

    private static let key = "captionSettings.v2"

    static func load() -> CaptionSettings {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? CaptionSettings()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
