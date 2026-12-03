import Foundation

struct DetectedLine: Identifiable, Hashable {
    let id = UUID()
    var text: String
    var isTask: Bool
}

/// Decides which recognised lines of handwriting are tasks.
/// A line counts as a task when it starts with a drawn box, or carries #flow, #task,
/// "todo" or "action". Bullets and numbers are stripped but don't make a line a task.
enum TaskDetector {
    // Boxes as handwriting recognition tends to read them: [ ], ☐, □, or a lone o / O / 0 / D before words.
    private static let boxPattern = #"^(\[\s?\]|☐|□|▢|❑|[oO0D](?=\s))\s*"#
    private static let bulletPattern = #"^([-–—•*>·]|\d{1,2}[.)])\s*"#
    private static let tagPattern = #"#\s?(flow|task)\b"#

    static func detect(_ lines: [String]) -> [DetectedLine] {
        lines.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { return nil }

            let (afterBox, boxed) = stripBox(trimmed)
            let afterBullet = strip(bulletPattern, from: afterBox)
            let lower = afterBullet.lowercased()
            let tagged = lower.range(of: tagPattern, options: .regularExpression) != nil
            let keyword = lower.hasPrefix("todo") || lower.hasPrefix("to do") || lower.hasPrefix("action")

            let text = clean(afterBullet)
            guard !text.isEmpty else { return nil }
            return DetectedLine(text: text, isTask: boxed || tagged || keyword)
        }
    }

    /// Removes a leading box. A lone letter only counts as a box when at least two words follow it.
    static func stripBox(_ line: String) -> (String, Bool) {
        guard let range = line.range(of: boxPattern, options: .regularExpression) else { return (line, false) }
        let rest = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return (line, false) }
        let matched = line[range].trimmingCharacters(in: .whitespaces)
        let isLetter = matched.count == 1 && "oO0D".contains(matched)
        if isLetter && rest.split(separator: " ").count < 2 {
            return (line, false)
        }
        return (rest, true)
    }

    private static func strip(_ pattern: String, from line: String) -> String {
        guard let range = line.range(of: pattern, options: .regularExpression) else { return line }
        return String(line[range.upperBound...])
    }

    private static func clean(_ line: String) -> String {
        line.replacingOccurrences(of: tagPattern, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(to ?do|action)\s*[:\-–]?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":-–"))
            .trimmingCharacters(in: .whitespaces)
    }
}
