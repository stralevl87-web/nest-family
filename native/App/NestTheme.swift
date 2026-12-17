import SwiftUI
import UIKit

/// Adaptive palette inspired by the NEST brand. Light mode retains system surfaces.
enum NestTheme {
    private static func adaptive(_ light: UIColor, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            guard traits.userInterfaceStyle == .dark else { return light.resolvedColor(with: traits) }
            return UIColor(red: CGFloat((dark >> 16) & 255) / 255,
                           green: CGFloat((dark >> 8) & 255) / 255,
                           blue: CGFloat(dark & 255) / 255, alpha: 1)
        })
    }
    static let background = adaptive(.systemGroupedBackground, 0x263630)
    static let surface = adaptive(.secondarySystemGroupedBackground, 0x354740)
    static let inset = adaptive(.tertiarySystemFill, 0x2D4038)
    static let accent = adaptive(UIColor(red: 0.24, green: 0.43, blue: 0.36, alpha: 1), 0xA4C5B4)
}
