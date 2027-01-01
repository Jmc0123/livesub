import XCTest
@testable import CaptionCore

final class WordListTests: XCTestCase {
    func testSlangBecomesPlainEnglish() {
        XCTAssertEqual(Slang.plain("That is no cap, bro"), "That is I'm not lying, bro")
        XCTAssertEqual(Slang.plain("We’re cooked."), "We're doomed.")
        XCTAssertEqual(Slang.plain("Lowkey I'm gonna win"), "Kind of I'm going to win")
    }

    func testLongestPhraseWins() {
        XCTAssertEqual(Slang.plain("not gonna lie, it's good"), "honestly, it's good")
    }

    func testOrdinaryWordsAreUntouched() {
        for text in ["I bought a new cap", "He sustained an injury", "The soup is salty", "I cooked dinner", "midnight", ""] {
            XCTAssertEqual(Slang.plain(text), text)
        }
    }

    func testEveryPhraseIsLowercase() {
        // The lookup uses lowercased text, so a capital in a key would never match.
        for phrase in Slang.meanings.keys { XCTAssertEqual(phrase, phrase.lowercased()) }
    }

    func testOwnWordsComeFirstWithoutDuplicates() {
        let words = Vocabulary.words(custom: " Juicer，xqc, ,Felix ")
        XCTAssertEqual(Array(words.prefix(3)), ["Juicer", "xqc", "Felix"])
        XCTAssertFalse(words.contains("xQC"))
    }

    func testVocabularyIsLimited() {
        let many = (0..<300).map { "word\($0)" }.joined(separator: ",")
        XCTAssertEqual(Vocabulary.words(custom: many).count, Vocabulary.limit)
        XCTAssertLessThanOrEqual(Vocabulary.streaming.count, Vocabulary.limit)
    }
}
