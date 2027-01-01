import Foundation

/// Text made comparable. Only what looks the same to a person is made equal: kinds of
/// quotation marks, of spaces, and line breaks. A capital letter stays one.
enum PlainText {
    static func of(_ text: String) -> String {
        let mapped = text.precomposedStringWithCanonicalMapping.map { character -> Character in
            switch character {
            case "\u{201C}", "\u{201D}", "\u{201E}": "\""
            case "\u{2018}", "\u{2019}": "'"
            default: character.isWhitespace ? " " : character
            }
        }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// Characters that nobody sees, such as those that turn the direction of text or
    /// have no width. A name with one is not the name that it seems to be.
    static func hidesCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .format, .privateUse, .unassigned: true
            case .control: !["\n", "\t", "\r"].contains($0)
            default: false
            }
        }
    }

    /// Whether letters of the Latin alphabet stand beside Greek or Cyrillic ones, which
    /// can look the same.
    static func mixesAlphabets(_ text: String) -> Bool {
        var latin = false, other = false
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x41...0x24F: latin = true
            case 0x370...0x52F: other = true
            default: break
            }
        }
        return latin && other
    }

    /// How many characters must be changed, added or removed to make one of the other.
    static func distance(_ one: String, _ other: String) -> Int {
        let one = Array(one), other = Array(other)
        guard !one.isEmpty, !other.isEmpty else { return max(one.count, other.count) }
        var row = Array(0...other.count)
        for i in 1...one.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...other.count {
                let changed = diagonal + (one[i - 1] == other[j - 1] ? 0 : 1)
                diagonal = row[j]
                row[j] = min(changed, row[j] + 1, row[j - 1] + 1)
            }
        }
        return row[other.count]
    }
}
