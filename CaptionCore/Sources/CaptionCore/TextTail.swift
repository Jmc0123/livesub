import Foundation

public enum TextTail {
    /// Returns the longest ending of `text` that satisfies `fits`, cut at a word start
    /// (or at any Chinese/Japanese character). Captions keep the newest words this way.
    public static func longestFitting(_ text: String, fits: (String) -> Bool) -> String {
        if text.isEmpty || fits(text) { return text }
        let starts = cutPoints(in: text)
        // Shorter endings are later in `starts`, so binary-search the first one that fits.
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if fits(String(text[starts[mid]...])) { high = mid } else { low = mid + 1 }
        }
        return low < starts.count ? String(text[starts[low]...]) : ""
    }

    private static func cutPoints(in text: String) -> [String.Index] {
        var points: [String.Index] = []
        var previousIsSpace = false
        for index in text.indices {
            let character = text[index]
            if !character.isWhitespace && index != text.startIndex
                && (previousIsSpace || isIdeograph(character)) {
                points.append(index)
            }
            previousIsSpace = character.isWhitespace
        }
        return points
    }

    private static func isIdeograph(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value)
    }
}
