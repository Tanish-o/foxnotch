import AppKit
import SwiftUI

/// FOXNOTCH's visual language: purple neon accents on deep black (Dark, the
/// default) or on a clean light surface (Light).
///
/// Every island colour comes from here. Each token has a dark and a light
/// value and resolves from the appearance of the view drawing it, which
/// `AppearanceManager` sets from Settings › Appearance (Light, Dark, or
/// System, following macOS live). The dark values are FOXNOTCH's original
/// colours, unchanged.
enum Theme {
    /// Signature purple (#9D5CFF), the same in both appearances.
    static let purple = Color(red: 0.616, green: 0.361, blue: 1.0)
    /// Highlight purple: brighter on dark (#C49BFF), deeper on light
    /// (#7638E0) so highlighted text and symbols stay readable.
    static let purpleLight = Color(light: NSColor(srgbRed: 0.463, green: 0.220, blue: 0.878, alpha: 1),
                                   dark: NSColor(srgbRed: 0.77, green: 0.61, blue: 1.0, alpha: 1))
    /// Deep purple for gradients (#6A2BE0).
    static let purpleDeep = Color(red: 0.416, green: 0.169, blue: 0.878)
    /// The bright purple of the island's glow, the same in both appearances.
    static let glowLight = Color(red: 0.77, green: 0.61, blue: 1.0)

    /// The island itself: black, or a soft white with a hint of violet.
    static let surface = Color(light: NSColor(srgbRed: 0.972, green: 0.966, blue: 0.984, alpha: 1), dark: .black)
    /// Floating panels inside the island (the Apps launcher).
    static let elevated = Color(light: .white, dark: NSColor(white: 0.09, alpha: 1))
    static let raised = Color(light: NSColor(white: 0, alpha: 0.05), dark: NSColor(white: 1, alpha: 0.07))
    static let raisedHover = Color(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.12))
    /// Cards and panels (agents, stats).
    static let card = Color(light: NSColor(white: 0, alpha: 0.04), dark: NSColor(white: 1, alpha: 0.055))
    /// Hairline borders.
    static let hairline = Color(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.08))
    /// Progress tracks and empty bars.
    static let track = Color(light: NSColor(white: 0, alpha: 0.1), dark: NSColor(white: 1, alpha: 0.12))
    static let primaryText = Color(light: NSColor(srgbRed: 0.10, green: 0.09, blue: 0.13, alpha: 1), dark: .white)
    static let secondaryText = Color(light: NSColor(srgbRed: 0.10, green: 0.09, blue: 0.13, alpha: 0.62), dark: NSColor(white: 1, alpha: 0.62))
    static let tertiaryText = Color(light: NSColor(srgbRed: 0.10, green: 0.09, blue: 0.13, alpha: 0.42), dark: NSColor(white: 1, alpha: 0.4))
    /// Text and symbols on a purple fill: white in both.
    static let onAccent = Color.white
    /// Status colours (good, warning, critical): the original bright tones
    /// on dark, deeper ones on light so they read as text.
    static let positive = Color(light: NSColor(srgbRed: 0.10, green: 0.58, blue: 0.27, alpha: 1),
                                dark: NSColor(srgbRed: 0.36, green: 0.86, blue: 0.48, alpha: 1))
    static let warning = Color(light: NSColor(srgbRed: 0.78, green: 0.45, blue: 0.0, alpha: 1),
                               dark: NSColor(srgbRed: 1.0, green: 0.68, blue: 0.2, alpha: 1))
    static let critical = Color(light: NSColor(srgbRed: 0.84, green: 0.16, blue: 0.16, alpha: 1),
                                dark: NSColor(srgbRed: 1.0, green: 0.33, blue: 0.33, alpha: 1))

    /// A translucent wash over the surface: white at `opacity` on dark
    /// (exactly the original look), a slightly lighter black tint on light.
    static func wash(_ opacity: Double) -> Color {
        Color(light: NSColor(white: 0, alpha: opacity * 0.75), dark: NSColor(white: 1, alpha: opacity))
    }

    /// Drop shadows under floating panels.
    static let shadow = Color(light: NSColor(white: 0, alpha: 0.16), dark: NSColor(white: 0, alpha: 0.6))

    static let accentGradient = LinearGradient(
        colors: [glowLight, purple, purpleDeep],
        startPoint: .top, endPoint: .bottom
    )

    static let borderGradient = LinearGradient(
        colors: [purple.opacity(0.15), purple.opacity(0.85)],
        startPoint: .top, endPoint: .bottom
    )

    enum Font {
        static let title = SwiftUI.Font.system(size: 14, weight: .semibold, design: .rounded)
        static let body = SwiftUI.Font.system(size: 12, weight: .regular)
        static let caption = SwiftUI.Font.system(size: 10.5, weight: .medium)
        static let compactTitle = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let compactSubtitle = SwiftUI.Font.system(size: 10, weight: .regular)
    }
}

extension Color {
    /// A colour with a value for each appearance, resolved by AppKit from
    /// the appearance of whatever draws it (and re-resolved live when that
    /// changes).
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]).map {
                $0 == .darkAqua || $0 == .vibrantDark
            } == true ? dark : light
        })
    }
}
