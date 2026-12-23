import Foundation

struct CaptionSettings: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case slim, standard, tall

        var id: Self { self }
        var label: String {
            switch self {
            case .slim: "细长"
            case .standard: "标准"
            case .tall: "高"
            }
        }
        /// Canvas size in pixels. The Picture in Picture window copies this aspect ratio.
        var canvas: CGSize {
            switch self {
            case .slim: CGSize(width: 1080, height: 320)
            case .standard: CGSize(width: 1080, height: 480)
            case .tall: CGSize(width: 1080, height: 810)
            }
        }
    }

    var shape = Shape.standard
    /// Font size in canvas pixels.
    var fontSize = 56.0
    var highFidelity = false
    var fastRecognition = true

    private static let key = "captionSettings"

    static func load() -> CaptionSettings {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? CaptionSettings()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
