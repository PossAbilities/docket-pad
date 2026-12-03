import SwiftUI
import UIKit

/// The duplicate-book look: navy cover, white top sheets on a grey desk,
/// carbon-yellow copies with blue impression text, red sheet numbers.
enum Brand {
    static let navy = Color(hex: 0x1E2235)
    static let navyRaised = Color(hex: 0x2A2F47)
    static let desk = Color(hex: 0xE9EAE6)
    static let carbon = Color(hex: 0xFFE9A0)
    static let impression = Color(hex: 0x2B3A9E)
    static let serial = Color(hex: 0xB3322A)
    static let ink = Color(hex: 0x1B1C22)
    static let secondary = Color(hex: 0x5D5F6A)
    static let perforation = Color(hex: 0xC3C4BC)
    static let record = Color(hex: 0xC7362B)

    static let uiNavy = UIColor(hex: 0x1E2235)
    static let uiSerial = UIColor(hex: 0xB3322A)

    /// Archivo Narrow Bold, bundled (SIL Open Font Licence). Falls back to the system font.
    static func heading(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom("ArchivoNarrow-Bold", size: size, relativeTo: style)
    }

    /// Sheet numbers and times.
    static func serialFont(_ size: CGFloat = 13) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }

    static func sheetLabel(_ number: Int) -> String {
        String(format: "No %04d", number)
    }

    static func applyAppearance() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = UIColor(hex: 0xE9EAE6)
        bar.shadowColor = .clear
        let titleFont = UIFont(name: "ArchivoNarrow-Bold", size: 20) ?? .systemFont(ofSize: 18, weight: .semibold)
        let largeFont = UIFont(name: "ArchivoNarrow-Bold", size: 38) ?? .systemFont(ofSize: 34, weight: .bold)
        bar.titleTextAttributes = [.font: titleFont, .foregroundColor: uiNavy]
        bar.largeTitleTextAttributes = [.font: largeFont, .foregroundColor: uiNavy]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// The dashed tear line between a top sheet and its carbon copy.
struct Perforation: View {
    var body: some View {
        HorizontalLine()
            .stroke(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .foregroundStyle(Brand.perforation)
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// White top-sheet card used throughout.
struct SheetCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: Brand.navy.opacity(0.08), radius: 6, y: 3)
    }
}
