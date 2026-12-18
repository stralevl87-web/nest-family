import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Adaptive warm milk / muted sage palette inspired by the NEST brand.
/// Keep semantic system text and status colors for legibility.
enum NestTheme {
    #if os(macOS)
    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }
    #else
    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            rgb(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
    #endif
    static let background = adaptive(0xF0EBE1, 0x263630)
    static let surface = adaptive(0xFAF7EF, 0x354740)
    static let inset = adaptive(0xE4E3D6, 0x2D4038)
    static let accent = adaptive(0x416956, 0xA4C5B4)
}
