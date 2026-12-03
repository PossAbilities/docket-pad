import UIKit

/// Draws the paper behind the ink: rules, dots, grids, the Cornell split, the minutes layout
/// with its carbon strip for actions, and the red sheet number.
enum PaperRenderer {
    static let ruleSpacing: CGFloat = 34
    static let firstRule: CGFloat = 104

    private static let rule = UIColor(hex: 0xD6E0F0)
    private static let margin = UIColor(hex: 0xEAB3A7)
    private static let grid = UIColor(hex: 0xE2E3DE)
    private static let dot = UIColor(hex: 0xA6A8AE)
    private static let carbon = UIColor(hex: 0xFFE9A0)
    private static let perforation = UIColor(hex: 0xC3C4BC)
    private static let impression = UIColor(hex: 0x2B3A9E)

    static func image(for layout: PageLayout, size: CGSize, sheetNumber: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))

            switch layout {
            case .blank:
                break
            case .lined:
                drawRules(c, size: size, from: firstRule, to: size.height - 40)
                drawMargin(c, x: 64, height: size.height)
            case .dots:
                drawDots(c, size: size)
            case .squared:
                drawGrid(c, size: size)
            case .cornell:
                let summaryTop = size.height - 220
                drawRules(c, size: size, from: firstRule, to: summaryTop)
                stroke(c, from: CGPoint(x: size.width * 0.3, y: firstRule - 30), to: CGPoint(x: size.width * 0.3, y: summaryTop), colour: margin, width: 1.5)
                stroke(c, from: CGPoint(x: 0, y: summaryTop), to: CGPoint(x: size.width, y: summaryTop), colour: margin, width: 1.5)
                label("Summary", at: CGPoint(x: 24, y: summaryTop + 10))
            case .minutes:
                let actionsTop = size.height * 0.74
                label("Meeting", at: CGPoint(x: 24, y: 40))
                label("Who's here", at: CGPoint(x: size.width * 0.55, y: 40))
                drawRules(c, size: size, from: firstRule, to: actionsTop - 10)
                drawMargin(c, x: 64, height: actionsTop)
                carbon.setFill()
                c.fill(CGRect(x: 0, y: actionsTop, width: size.width, height: size.height - actionsTop))
                c.saveGState()
                c.setLineDash(phase: 0, lengths: [6, 4])
                stroke(c, from: CGPoint(x: 0, y: actionsTop), to: CGPoint(x: size.width, y: actionsTop), colour: perforation, width: 2)
                c.restoreGState()
                label("Actions (these go to Flow)", at: CGPoint(x: 24, y: actionsTop + 12), colour: impression)
            case .todo:
                var y: CGFloat = firstRule
                while y < size.height - 40 {
                    let box = CGRect(x: 32, y: y - 22, width: 18, height: 18)
                    c.setStrokeColor(UIColor(hex: 0x8E9097).cgColor)
                    c.setLineWidth(1.5)
                    c.stroke(box)
                    stroke(c, from: CGPoint(x: 64, y: y), to: CGPoint(x: size.width - 24, y: y), colour: rule, width: 1)
                    y += 48
                }
            }

            let number = Brand.sheetLabel(sheetNumber) as NSString
            let font = UIFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Brand.uiSerial]
            let w = number.size(withAttributes: attrs).width
            number.draw(at: CGPoint(x: size.width - w - 20, y: 18), withAttributes: attrs)
        }
    }

    private static func drawRules(_ c: CGContext, size: CGSize, from top: CGFloat, to bottom: CGFloat) {
        var y = top
        while y < bottom {
            stroke(c, from: CGPoint(x: 0, y: y), to: CGPoint(x: size.width, y: y), colour: rule, width: 1)
            y += ruleSpacing
        }
    }

    private static func drawMargin(_ c: CGContext, x: CGFloat, height: CGFloat) {
        stroke(c, from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: height), colour: margin, width: 1)
    }

    private static func drawDots(_ c: CGContext, size: CGSize) {
        dot.setFill()
        var y: CGFloat = 24
        while y < size.height {
            var x: CGFloat = 24
            while x < size.width {
                c.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                x += 24
            }
            y += 24
        }
    }

    private static func drawGrid(_ c: CGContext, size: CGSize) {
        var x: CGFloat = 0
        while x < size.width {
            stroke(c, from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: size.height), colour: grid, width: 1)
            x += 24
        }
        var y: CGFloat = 0
        while y < size.height {
            stroke(c, from: CGPoint(x: 0, y: y), to: CGPoint(x: size.width, y: y), colour: grid, width: 1)
            y += 24
        }
    }

    private static func stroke(_ c: CGContext, from a: CGPoint, to b: CGPoint, colour: UIColor, width: CGFloat) {
        c.setStrokeColor(colour.cgColor)
        c.setLineWidth(width)
        c.move(to: a)
        c.addLine(to: b)
        c.strokePath()
    }

    private static func label(_ text: String, at point: CGPoint, colour: UIColor = UIColor(hex: 0x5D5F6A)) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: colour
        ]
        (text as NSString).draw(at: point, withAttributes: attrs)
    }
}
