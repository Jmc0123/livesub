import CoreGraphics
import Foundation

/// The language being spoken. Captions show it on top, with the other language below.
enum SpokenLanguage: String, Codable, CaseIterable, Identifiable {
    case english, chinese

    var id: Self { self }
    var other: SpokenLanguage { self == .english ? .chinese : .english }
    var label: LocalText { self == .english ? LocalText("英文", "English") : LocalText("中文", "Chinese") }
    var speechLocale: Locale { Locale(identifier: self == .english ? "en-US" : "zh-CN") }
    var translationLanguage: Locale.Language {
        Locale.Language(identifier: self == .english ? "en" : "zh-Hans")
    }
    var sample: String { self == .english ? "Captions will appear here" : "字幕会显示在这里" }
    /// Goes between two phrases. Chinese does not use spaces.
    var separator: String { self == .english ? " " : "" }
}

struct CaptionSettings: Codable, Equatable {
    enum Recognition: String, Codable, CaseIterable, Identifiable {
        case fast, accurate, vocabulary

        var id: Self { self }
        var label: LocalText {
            switch self {
            case .fast: LocalText("快速", "Fast")
            case .accurate: LocalText("准确", "Accurate")
            case .vocabulary: LocalText("词库", "Word list")
            }
        }
    }

    /// Where captions go on the page that plays video inside the app.
    enum WatchLayout: String, Codable { case onVideo, below }

    enum Shape: String, Codable, CaseIterable, Identifiable {
        case line, slim, standard, tall

        var id: Self { self }
        var label: LocalText {
            switch self {
            case .line: LocalText("超细", "Thin")
            case .slim: LocalText("细长", "Slim")
            case .standard: LocalText("标准", "Standard")
            case .tall: LocalText("高", "Tall")
            }
        }
        /// Canvas size in pixels for both texts.
        var fullCanvas: CGSize {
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
    var recognition = Recognition.fast
    /// Extra words for the word list, separated by commas.
    var customWords = ""
    var interface = AppLanguage.chinese
    var translationOnly = false
    var watchLayout = WatchLayout.onVideo
    /// Font size in points.
    var watchFontSize = 26.0
    /// Middle of the captions, as a part of the width and height, so it also fits after turning the device.
    var watchPlace = CGPoint(x: 0.5, y: 0.86)

    /// The Picture in Picture window copies this aspect ratio.
    var canvas: CGSize {
        let full = shape.fullCanvas
        guard translationOnly else { return full }
        // Leaves out one text and the space between the two, so the letters keep their size.
        return CGSize(width: full.width, height: (full.height + shape.padding) / 2)
    }

    private static let key = "captionSettings.v2"

    static func load() -> CaptionSettings {
        if let saved = UserDefaults.standard.data(forKey: key)
            .flatMap({ try? JSONDecoder().decode(Self.self, from: $0) }) { return saved }
        var fresh = CaptionSettings()
        if Locale.preferredLanguages.first?.hasPrefix("zh") != true { fresh.interface = .english }
        return fresh
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

extension CaptionSettings {
    /// Settings saved by an older version lack the newer keys. The generated decoder would reject them,
    /// and the user would lose every choice after an update.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        language = try values.decodeIfPresent(SpokenLanguage.self, forKey: .language) ?? language
        shape = try values.decodeIfPresent(Shape.self, forKey: .shape) ?? shape
        fontSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? fontSize
        highFidelity = try values.decodeIfPresent(Bool.self, forKey: .highFidelity) ?? highFidelity
        recognition = try values.decodeIfPresent(Recognition.self, forKey: .recognition) ?? recognition
        customWords = try values.decodeIfPresent(String.self, forKey: .customWords) ?? customWords
        interface = try values.decodeIfPresent(AppLanguage.self, forKey: .interface) ?? interface
        translationOnly = try values.decodeIfPresent(Bool.self, forKey: .translationOnly) ?? translationOnly
        watchLayout = try values.decodeIfPresent(WatchLayout.self, forKey: .watchLayout) ?? watchLayout
        watchFontSize = try values.decodeIfPresent(Double.self, forKey: .watchFontSize) ?? watchFontSize
        watchPlace = try values.decodeIfPresent(CGPoint.self, forKey: .watchPlace) ?? watchPlace
    }
}
