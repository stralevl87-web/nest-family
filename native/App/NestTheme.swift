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
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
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
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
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

/// A single semantic palette for family folders, categories and their lists.
/// Color is decorative; icon and label always identify the destination.
struct NestFolderStyle {
    let ink: Color
    let wash: Color

    private init(_ lightInk: UInt32, _ darkInk: UInt32, _ lightWash: UInt32, _ darkWash: UInt32) {
        ink = NestTheme.adaptive(lightInk, darkInk)
        wash = NestTheme.adaptive(lightWash, darkWash)
    }

    static let blue = Self(0x315F91, 0xB3D2F7, 0xE2ECF7, 0x344A60)
    static let rose = Self(0xA14A65, 0xF4B8CA, 0xF7E3E9, 0x573B49)
    static let violet = Self(0x76519B, 0xD8BFF5, 0xEEE5F8, 0x493D60)
    static let amber = Self(0x8A5C20, 0xF3D29B, 0xF8ECD6, 0x51452F)
    static let sage = Self(0x386C53, 0xB4DEC5, 0xE0EEE4, 0x344D40)
    static let teal = Self(0x286D73, 0xA9DDE0, 0xE0F0F0, 0x304F50)
    static let coral = Self(0xA54B40, 0xF5BDB3, 0xF8E5DF, 0x573F39)
    static let clay = Self(0x865B42, 0xE9C3A8, 0xF0E5DA, 0x504236)
    static let slate = Self(0x52657B, 0xC0D1E4, 0xE5EBF0, 0x394954)

    static func family(_ id: String) -> Self {
        switch id {
        case "a": return .blue
        case "d": return .rose
        case "v": return .violet
        case "e": return .amber
        default: return .sage
        }
    }

    static func category(_ id: String) -> Self {
        switch id {
        case "health": return .coral
        case "wishlist": return .violet
        case "purchases": return .sage
        case "development", "school": return .blue
        case "city": return .slate
        case "home", "repair": return .clay
        case "rest", "leisure": return .teal
        case "clubs", "games", "learning": return .amber
        case "children": return .rose
        case "kitchen": return .coral
        default: return .sage
        }
    }

    static func rest(_ id: String) -> Self {
        switch id {
        case "calm": return .sage
        case "body": return .teal
        case "nature": return .amber
        case "creative": return .violet
        case "fun": return .blue
        default: return .rose
        }
    }
}

struct NestFolderGlyph: View {
    let icon: String
    let style: NestFolderStyle
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(style.ink)
            .frame(width: size, height: size)
            .background(style.wash, in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}
