import AppKit
import SwiftUI
import UsageCore

/// Decorative gold never replaces the green/gray/red pacing status.
public enum ValhallaTheme {
    /// Bake white into a non-template image so the status bar does not substitute black.
    @MainActor public static func menuShieldImage() -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: "shield.lefthalf.filled",
                                   accessibilityDescription: "AI usage") else { return nil }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            NSColor.white.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "AI usage"
        return image
    }

    /// All data-bearing colors share the same classification; no assessment is neutral.
    public static func nativePacingColor(_ pacing: UsagePacing?) -> NSColor {
        switch pacing?.classification {
        case .below: .systemGreen
        case .above: .systemRed
        case .on, nil: .systemGray
        }
    }

    public static func pacingColor(_ pacing: UsagePacing?) -> Color {
        Color(nsColor: nativePacingColor(pacing))
    }

    public static let gold = Color(red: 0.87, green: 0.72, blue: 0.43)
    public static let goldHighlight = Color(red: 0.98, green: 0.88, blue: 0.63)
    public static let bronze = Color(red: 0.60, green: 0.43, blue: 0.22)
    public static let ink = Color(red: 0.075, green: 0.085, blue: 0.095)
    public static let metal = Color(red: 0.14, green: 0.16, blue: 0.175)
    public static let text = Color(red: 0.94, green: 0.92, blue: 0.86)
    public static let secondaryText = Color(red: 0.76, green: 0.77, blue: 0.75)

    public static var menuGold: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark
                ? NSColor(srgbRed: 0.94, green: 0.80, blue: 0.52, alpha: 1)
                : NSColor(srgbRed: 0.46, green: 0.31, blue: 0.09, alpha: 1)
        }
    }

    public static var menuFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    }
}

public struct ValhallaSurface: View {
    public init() {}
    public var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(LinearGradient(colors: [ValhallaTheme.metal, ValhallaTheme.ink],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(ValhallaTheme.gold.opacity(0.32), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

/// A small geometric, rune-inspired accent; it carries no data or text meaning.
struct ValhallaMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = rect.midX
        path.move(to: CGPoint(x: center, y: rect.maxY))
        path.addLine(to: CGPoint(x: center, y: rect.minY))
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.4))
        path.addLine(to: CGPoint(x: center, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.4))
        return path
    }
}
