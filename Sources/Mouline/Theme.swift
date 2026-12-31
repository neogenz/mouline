import AppKit
import SwiftUI

/// Almost everything is neutral: a colour only tells a state.
enum Palette {
    static let window = dynamic(0xFAFAFA, 0x161616)
    static let card = dynamic(0xFFFFFF, 0x1B1B1B)
    static let frame = overlay(0.03)
    static let stroke = overlay(0.08)
    static let text = dynamic(0x262626, 0xF5F5F5)
    static let secondary = dynamic(0x676767, 0x8E8E8E)
    static let safe = dynamic(0x10B981, 0x10B981)
    static let confirm = dynamic(0xF59E0B, 0xF59E0B)
    static let danger = dynamic(0xEF4444, 0xEF4444)

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        color { isDark, _ in
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
        }
    }

    /// "Increase contrast" doubles the opacity of the lines.
    private static func overlay(_ opacity: Double) -> Color {
        color { isDark, isContrasted in NSColor(white: isDark ? 1 : 0, alpha: opacity * (isContrasted ? 2 : 1)) }
    }

    private static func color(_ make: @escaping @Sendable (_ isDark: Bool, _ isContrasted: Bool) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ])
            return make(
                match == .darkAqua || match == .accessibilityHighContrastDarkAqua,
                match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua)
        })
    }
}

extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Palette.card).shadow(color: .black.opacity(0.05), radius: 1, y: 1))
            .overlay(shape.strokeBorder(Palette.stroke))
    }

    /// The frame around the cards.
    func framed() -> some View {
        padding(4).background(Palette.frame, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension EnvironmentValues {
    /// True for `--capture`, which cannot draw the controls of the system.
    @Entry var isCapture = false
}
