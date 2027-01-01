import Foundation

/// Rewrites streamer slang as plain English before translation, because the on-device translator takes it literally.
/// The caption on screen keeps the original words.
/// Only phrases with one likely meaning belong here. "Cap", "bet" or "salty" alone are often meant literally.
public enum Slang {
    static let meanings: [String: String] = [
        // Spoken contractions
        "gonna": "going to", "wanna": "want to", "gotta": "have to", "lemme": "let me", "gimme": "give me",
        "kinda": "kind of", "dunno": "don't know", "ngl": "honestly", "not gonna lie": "honestly",
        // Honesty and emphasis
        "no cap": "I'm not lying", "that's cap": "that's a lie", "stop the cap": "stop lying",
        "fr fr": "seriously", "for real for real": "seriously", "deadass": "seriously",
        "lowkey": "kind of", "low-key": "kind of", "highkey": "really", "no shot": "no way",
        // Praise
        "goated": "the best ever", "the goat": "the greatest of all time", "bussin": "really good",
        "hits different": "feels especially good", "pog": "awesome", "poggers": "awesome", "rizz": "charm",
        // Criticism
        "sus": "suspicious", "that's mid": "that's mediocre", "it's mid": "it's mediocre", "so mid": "so mediocre",
        "skill issue": "you're just not good enough", "touch grass": "go outside and get a life",
        "big yikes": "how embarrassing", "brain rot": "mindless content", "brainrot": "mindless content",
        "glazing": "overpraising", "copium": "self-deception", "down bad": "desperate",
        // Trouble and emotion
        "i'm cooked": "I'm doomed", "we're cooked": "we're doomed", "you're cooked": "you're doomed",
        "he's cooked": "he's doomed", "she's cooked": "she's doomed", "they're cooked": "they're doomed",
        "let him cook": "let him do his thing", "let me cook": "let me do my thing",
        "crash out": "lose control", "crashing out": "losing control", "malding": "furious",
        "caught in 4k": "caught red-handed on camera", "my bad": "sorry, my fault",
        "take the l": "accept the loss", "took the l": "accepted the loss", "took an l": "suffered a loss",
        // Games
        "gg": "good game", "aura farming": "trying to look cool", "cracked at": "amazing at",
    ]

    private static let pattern: NSRegularExpression = {
        // Longest first, so "not gonna lie" wins over "gonna".
        let phrases = meanings.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern)
        return try! NSRegularExpression(
            pattern: "(?<![\\w'-])(?:\(phrases.joined(separator: "|")))(?![\\w'-])", options: .caseInsensitive)
    }()

    public static func plain(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "’", with: "'")
        let matches = pattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
        // From the end, so the earlier ranges stay valid.
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result),
                  var meaning = meanings[result[range].lowercased()] else { continue }
            if range.lowerBound == result.startIndex, result[range].first?.isUppercase == true {
                meaning = meaning.prefix(1).uppercased() + meaning.dropFirst()
            }
            result.replaceSubrange(range, with: meaning)
        }
        return result
    }
}
