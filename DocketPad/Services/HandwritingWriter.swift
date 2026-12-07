import PencilKit
import UIKit

/// A handwriting style the app can write in. Each is a single-line (pen-stroke) font,
/// so the words land on the page as real ink you can erase, lasso and highlight.
enum HandwritingStyle: String, CaseIterable, Identifiable {
    case casual, script, neat

    static let storageKey = "handwritingStyle"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .casual: return "Casual"
        case .script: return "Joined-up"
        case .neat: return "Neat print"
        }
    }

    static var current: HandwritingStyle {
        HandwritingStyle(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .casual
    }
}

/// Where on a page to write: a column of ruled lines.
struct WritingRegion {
    var x: CGFloat
    var width: CGFloat
    var firstBaseline: CGFloat
    var lastBaseline: CGFloat
    var lineSpacing: CGFloat = PaperRenderer.ruleSpacing
}

/// Turns text into PencilKit strokes in a handwriting style.
enum HandwritingWriter {
    struct Glyph {
        let advance: CGFloat
        let strokes: [[CGPoint]]
    }

    struct Font {
        let capHeight: CGFloat
        let glyphs: [Character: Glyph]
    }

    struct Result {
        var strokes: [PKStroke]
        /// Lines that didn't fit in the region, to carry on somewhere else.
        var leftover: [String]
        /// Baseline of the last line written, or nil if nothing was written.
        var lastBaseline: CGFloat?
    }

    /// Cap height on the page. Rules are 34pt apart, so this sits within them like neat
    /// writing, with room for tails and capitals. (Font cap heights are measured from "H".)
    static let capHeight: CGFloat = 15
    static let penWidth: CGFloat = 2.2

    // MARK: Fonts

    private final class BundleToken {}
    private static var cache: [HandwritingStyle: Font] = [:]
    private static let lock = NSLock()

    static func loadedFont(_ style: HandwritingStyle) -> Font? {
        lock.lock()
        defer { lock.unlock() }
        if cache.isEmpty { cache = loadFonts() }
        return cache[style]
    }

    private static func loadFonts() -> [HandwritingStyle: Font] {
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "HandwritingFonts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fonts = root["fonts"] as? [[String: Any]] else { return [:] }

        var result: [HandwritingStyle: Font] = [:]
        for entry in fonts {
            guard let key = entry["key"] as? String,
                  let style = HandwritingStyle(rawValue: key),
                  let cap = (entry["capHeight"] as? NSNumber)?.doubleValue,
                  let rawGlyphs = entry["glyphs"] as? [String: [String: Any]] else { continue }
            var glyphs: [Character: Glyph] = [:]
            for (string, value) in rawGlyphs {
                guard let character = string.first, string.count == 1 else { continue }
                let advance = (value["a"] as? NSNumber)?.doubleValue ?? cap * 0.6
                let strokes = (value["s"] as? [[NSNumber]] ?? []).map { flat -> [CGPoint] in
                    stride(from: 0, to: flat.count - 1, by: 2).map {
                        CGPoint(x: flat[$0].doubleValue, y: flat[$0 + 1].doubleValue)
                    }
                }
                glyphs[character] = Glyph(advance: advance, strokes: strokes)
            }
            result[style] = Font(capHeight: cap, glyphs: glyphs)
        }
        return result
    }

    // MARK: Text clean-up

    /// Swaps characters the pen fonts don't have for ones they do.
    static func normalise(_ text: String) -> String {
        var out = ""
        for ch in text {
            switch ch {
            case "‘", "’", "‚", "′": out.append("'")
            case "“", "”", "„", "″": out.append("\"")
            case "–", "—", "−": out.append("-")
            case "•", "·", "▪", "◦": out.append("-")
            case "☐", "□", "▢", "❑": out.append("[ ]")
            case "…": out.append("...")
            case "\t": out.append(" ")
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: Layout

    static func measure(_ text: String, font: Font, scale: CGFloat) -> CGFloat {
        text.reduce(0) { $0 + (font.glyphs[$1]?.advance ?? font.glyphs[" "]?.advance ?? font.capHeight * 0.6) * scale }
    }

    /// Breaks lines to fit the width. Empty strings are kept as blank lines.
    static func wrap(_ lines: [String], width: CGFloat, font: Font, scale: CGFloat) -> [String] {
        var out: [String] = []
        for line in lines {
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if words.isEmpty { out.append(""); continue }
            var current = ""
            for word in words {
                let candidate = current.isEmpty ? word : current + " " + word
                if measure(candidate, font: font, scale: scale) <= width {
                    current = candidate
                    continue
                }
                if !current.isEmpty { out.append(current) }
                // A single word wider than the line gets broken by character.
                var piece = ""
                for ch in word {
                    if measure(piece + String(ch), font: font, scale: scale) > width, !piece.isEmpty {
                        out.append(piece)
                        piece = ""
                    }
                    piece.append(ch)
                }
                current = piece
            }
            if !current.isEmpty { out.append(current) }
        }
        return out
    }

    /// Writes lines into a region, one per rule. Returns the strokes and anything that didn't fit.
    static func write(
        _ lines: [String],
        in region: WritingRegion,
        style: HandwritingStyle = .current,
        colour: UIColor = .black,
        date: Date = Date()
    ) -> Result {
        guard let font = loadedFont(style) else { return Result(strokes: [], leftover: lines, lastBaseline: nil) }
        let scale = capHeight / font.capHeight
        let wrapped = wrap(lines.map(normalise), width: region.width, font: font, scale: scale)

        // Drop blank lines at the start so writing begins on the first rule.
        var queue = Array(wrapped.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty }))
        var strokes: [PKStroke] = []
        var baseline = region.firstBaseline
        var lastBaseline: CGFloat?
        let ink = PKInk(.pen, color: colour)

        while !queue.isEmpty, baseline <= region.lastBaseline + 0.5 {
            let line = queue.removeFirst()
            var x = region.x
            for ch in line {
                guard let glyph = font.glyphs[ch] ?? font.glyphs["?"] else { continue }
                for path in glyph.strokes where path.count > 1 {
                    // Font units are y-up from the baseline; the page is y-down.
                    let points = path.map { CGPoint(x: x + $0.x * scale, y: baseline - $0.y * scale) }
                    strokes.append(stroke(points, ink: ink, date: date))
                }
                x += glyph.advance * scale
            }
            if !line.isEmpty { lastBaseline = baseline }
            baseline += region.lineSpacing
        }
        return Result(strokes: strokes, leftover: queue, lastBaseline: lastBaseline)
    }

    /// One pen stroke through the points. Long straight segments get extra points
    /// so PencilKit's smoothing keeps the letter shapes.
    private static func stroke(_ points: [CGPoint], ink: PKInk, date: Date) -> PKStroke {
        var dense: [CGPoint] = [points[0]]
        for next in points.dropFirst() {
            let last = dense[dense.count - 1]
            let distance = hypot(next.x - last.x, next.y - last.y)
            let steps = max(1, Int(distance / 2.5))
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                dense.append(CGPoint(x: last.x + (next.x - last.x) * t, y: last.y + (next.y - last.y) * t))
            }
        }
        let size = CGSize(width: penWidth, height: penWidth)
        let controlPoints = dense.enumerated().map { index, point in
            PKStrokePoint(
                location: point,
                timeOffset: TimeInterval(index) * 0.004,
                size: size,
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: controlPoints, creationDate: date))
    }

    // MARK: Placement on a page

    /// Left edge and right margin of the writing area for a layout.
    static func columns(for layout: PageLayout, pageWidth: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let left: CGFloat
        switch layout {
        case .lined, .minutes: left = 76
        case .cornell: left = pageWidth * 0.3 + 12
        case .todo: left = 62
        case .blank, .dots, .squared: left = 40
        }
        return (left, max(120, pageWidth - left - 32))
    }

    /// The lowest rule text can sit on, matching where PaperRenderer stops the rules.
    static func lastBaseline(for layout: PageLayout, pageHeight: CGFloat) -> CGFloat {
        let limit: CGFloat
        switch layout {
        case .cornell: limit = pageHeight - 230
        case .minutes: limit = pageHeight * 0.74 - 12
        case .lined, .todo, .blank, .dots, .squared: limit = pageHeight - 40
        }
        let first = PaperRenderer.firstRule
        let rules = max(0, floor((limit - first) / PaperRenderer.ruleSpacing))
        return first + rules * PaperRenderer.ruleSpacing
    }

    /// The first rule below any ink already on the page.
    static func firstFreeBaseline(below drawing: PKDrawing) -> CGFloat {
        let first = PaperRenderer.firstRule
        guard !drawing.strokes.isEmpty else { return first }
        let bottom = drawing.bounds.maxY + 14
        let rulesDown = max(0, ceil((bottom - first) / PaperRenderer.ruleSpacing))
        return first + rulesDown * PaperRenderer.ruleSpacing
    }

    /// A small preview picture of a style, for settings.
    static func preview(_ style: HandwritingStyle, text: String = "Call Sam about the venue") -> UIImage {
        let region = WritingRegion(x: 4, width: 600, firstBaseline: 28, lastBaseline: 28)
        let result = write([text], in: region, style: style)
        let drawing = PKDrawing(strokes: result.strokes)
        let rect = CGRect(x: 0, y: 0, width: max(40, drawing.bounds.maxX + 6), height: 40)
        var image = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: rect, scale: 2)
        }
        return image
    }
}
