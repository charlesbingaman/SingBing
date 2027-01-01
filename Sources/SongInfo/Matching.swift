import Foundation
import Shared

/// Decides whether two names mean the same thing, and which names are worth asking about.
enum Matching {
    /// For comparing only: letters and digits, folded.
    static func key(_ text: String) -> String {
        var folded = text.replacingOccurrences(of: "&", with: " and ").folded
        if folded.hasPrefix("the ") { folded.removeFirst(4) }
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let (a, b) = (key(a), key(b))
        return !a.isEmpty && a == b
    }

    /// "Title (Deluxe Edition) [Remastered]" and "Title - Single" become "Title". "(Live)" stays: that is another record.
    static func plain(_ title: String) -> String {
        var text = title
        while let range = text.range(of: #"\s*[(\[][^()\[\]]*[)\]]\s*$"#, options: .regularExpression),
              text[range].range(of: extras, options: [.regularExpression, .caseInsensitive]) != nil, range.lowerBound > text.startIndex {
            text.removeSubrange(range)
        }
        if let range = text.range(of: #"\s+-\s+(EP|Single|(\d{4}\s+)?Remaster(ed)?(\s+\d{4})?)$"#, options: [.regularExpression, .caseInsensitive]),
           range.lowerBound > text.startIndex { text.removeSubrange(range) }
        return text
    }
    private static let extras = #"\b(deluxe|remaster(ed)?|edition|expanded|anniversary|bonus|explicit|clean|feat\.?|featuring|ft\.|with|(disc|disk|cd) ?\d+)(\b|\s|$)"#

    /// A name that may be sent. Placeholders and nameless songs are not asked about, and nothing longer than a real name leaves the Mac.
    static func askable(_ text: String) -> String? {
        guard let text = SafeText.line(text, limit: 201), text.count <= 200, !key(text).isEmpty else { return nil }
        let placeholder = #"^(unknown( (artist|album|title))?|untitled( \d+)?|no (artist|title|album)|(audio ?)?track ?\d+|new recording( \d+)?|n/?a)$"#
        return text.folded.range(of: placeholder, options: .regularExpression) == nil ? text : nil
    }
}
