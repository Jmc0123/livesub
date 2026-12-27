import Foundation

/// The language of the app's own buttons and texts. It has nothing to do with the language of the captions.
enum AppLanguage: String, Codable {
    case chinese, english

    var other: AppLanguage { self == .chinese ? .english : .chinese }

    /// Both versions sit next to each other in the code, so neither can be forgotten.
    func callAsFunction(_ chinese: String, _ english: String) -> String {
        self == .chinese ? chinese : english
    }

    func callAsFunction(_ text: LocalText) -> String { self(text.chinese, text.english) }
}

/// A text that is stored now and shown later, when the user may have switched language.
struct LocalText: Equatable, Sendable {
    let chinese: String
    let english: String

    init(_ chinese: String, _ english: String) {
        self.chinese = chinese
        self.english = english
    }
}
