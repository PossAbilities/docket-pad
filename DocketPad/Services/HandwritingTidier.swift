import PencilKit

/// Makes freshly written lines neater without changing the letters: each line of writing
/// is levelled (a sloping line is rotated flat) and, on ruled paper, sat on the nearest rule.
/// Drawings, highlighter and big shapes are left alone.
enum HandwritingTidier {
    /// Inks that are writing rather than colouring in.
    static func isWriting(_ stroke: PKStroke) -> Bool {
        switch stroke.ink.inkType {
        case .pen, .pencil, .monoline, .fountainPen: return true
        default: return false
        }
    }

    static func snapsToRules(_ layout: PageLayout) -> Bool {
        switch layout {
        case .lined, .cornell, .minutes: return true
        default: return false
        }
    }

    /// Tidies `strokes[from...]`, leaving earlier strokes untouched.
    static func tidy(_ strokes: [PKStroke], from start: Int, layout: PageLayout) -> [PKStroke] {
        guard start < strokes.count else { return strokes }
        var result = strokes
        let fresh = Array(start..<strokes.count).filter { isWriting(strokes[$0]) }
        for line in groupIntoLines(fresh, strokes: strokes) {
            guard let transform = transform(for: line.map { strokes[$0] }, layout: layout) else { continue }
            for index in line {
                result[index].transform = result[index].transform.concatenating(transform)
            }
        }
        return result
    }

    /// Groups strokes that sit on the same line of writing.
    static func groupIntoLines(_ indices: [Int], strokes: [PKStroke]) -> [[Int]] {
        let sorted = indices.sorted { strokes[$0].renderBounds.midY < strokes[$1].renderBounds.midY }
        var lines: [(band: ClosedRange<CGFloat>, members: [Int])] = []
        for index in sorted {
            let bounds = strokes[index].renderBounds
            if let last = lines.indices.last, lines[last].band.contains(bounds.midY) {
                let band = lines[last].band
                lines[last].band = min(band.lowerBound, bounds.minY)...max(band.upperBound, bounds.maxY)
                lines[last].members.append(index)
            } else {
                // Shrink the band a little so a tall loop doesn't swallow the next line.
                let inset = bounds.height * 0.15
                lines.append(((bounds.minY + inset)...(bounds.maxY - inset), [index]))
            }
        }
        return lines.map(\.members)
    }

    /// The rotation (and nudge onto the rule) for one line, or nil to leave it as it is.
    static func transform(for line: [PKStroke], layout: PageLayout) -> CGAffineTransform? {
        guard line.count >= 3 else { return nil }
        let bounds = line.reduce(CGRect.null) { $0.union($1.renderBounds) }
        let spacing = PaperRenderer.ruleSpacing
        // Text is wide and short; tall or tiny groups are probably drawings or marks.
        guard bounds.width >= 60, bounds.height <= spacing * 2.6, bounds.width > bounds.height * 1.5 else { return nil }

        // The bottom of each stroke traces the baseline.
        let bottoms = line.map { stroke -> CGPoint in
            let points = stroke.path.interpolatedPoints(by: .distance(3)).map { $0.location.applying(stroke.transform) }
            return points.max(by: { $0.y < $1.y }) ?? CGPoint(x: stroke.renderBounds.midX, y: stroke.renderBounds.maxY)
        }

        var transform = CGAffineTransform.identity
        let angle = slopeAngle(bottoms)
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        if abs(angle) > 0.012, abs(angle) < 0.3 {
            transform = CGAffineTransform(translationX: -centre.x, y: -centre.y)
                .concatenating(CGAffineTransform(rotationAngle: -angle))
                .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
        }

        if snapsToRules(layout) {
            let levelled = bottoms.map { $0.applying(transform).y }.sorted()
            let baseline = levelled[levelled.count / 2]
            let first = PaperRenderer.firstRule
            let rule = first + ((baseline - first) / spacing).rounded() * spacing
            // Sit just on the rule, but only if the line was clearly meant for it.
            let shift = rule - 2 - baseline
            if rule >= first, abs(shift) <= spacing * 0.45, abs(shift) >= 1 {
                transform = transform.concatenating(CGAffineTransform(translationX: 0, y: shift))
            }
        }
        return transform.isIdentity ? nil : transform
    }

    /// Least-squares slope through the points, as an angle.
    static func slopeAngle(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        let n = CGFloat(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / n
        let meanY = points.reduce(0) { $0 + $1.y } / n
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        for p in points {
            top += (p.x - meanX) * (p.y - meanY)
            bottom += (p.x - meanX) * (p.x - meanX)
        }
        guard bottom > 0 else { return 0 }
        return atan(top / bottom)
    }
}
