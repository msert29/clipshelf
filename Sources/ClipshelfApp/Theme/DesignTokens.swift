import SwiftUI
import AppKit
import ClipshelfCore

/// Centralized visual design tokens implementing Section 4 of the Clipshelf specification.
/// Panels are solid pure black in dark mode (not vibrancy) and flip cleanly for light mode
/// while keeping WCAG AA contrast (>= 4.5:1) for secondary text.
public struct ClipshelfTheme {
    public let colorScheme: ColorScheme
    public let increaseContrast: Bool

    public init(colorScheme: ColorScheme, increaseContrast: Bool = false) {
        self.colorScheme = colorScheme
        self.increaseContrast = increaseContrast
    }

    public var isDark: Bool { colorScheme == .dark }

    // Panel & surface tokens
    public var panelBG: Color {
        isDark ? Color(red: 0, green: 0, blue: 0) : Color(red: 0.97, green: 0.97, blue: 0.98)
    }

    public var popoverBG: Color {
        isDark ? Color(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0) : Color(red: 0.96, green: 0.96, blue: 0.97)
    }

    public var popoverBorder: Color {
        isDark
            ? Color.white.opacity(increaseContrast ? 0.28 : 0.08) // #FFFFFF14
            : Color.black.opacity(increaseContrast ? 0.25 : 0.12)
    }

    public var surfaceRaised: Color {
        isDark ? Color(red: 0x1F / 255.0, green: 0x1F / 255.0, blue: 0x1F / 255.0) : Color(red: 0.90, green: 0.90, blue: 0.92)
    }

    public var surfaceSubtle: Color {
        isDark ? Color(red: 0x14 / 255.0, green: 0x14 / 255.0, blue: 0x14 / 255.0) : Color(red: 0.93, green: 0.93, blue: 0.95)
    }

    // Text tokens (WCAG AA >= 4.5:1 guaranteed on panelBG and surfaceRaised)
    public var textPrimary: Color {
        isDark ? .white : Color(red: 0.08, green: 0.08, blue: 0.09)
    }

    public var textSecondary: Color {
        if isDark {
            return increaseContrast
                ? Color(white: 0.85)
                : Color(white: 0.72) // ~7.3:1 on #1F1F1F, ~10.6:1 on #000000
        } else {
            return increaseContrast
                ? Color(white: 0.22)
                : Color(white: 0.34) // ~6.8:1 on #E6E6EB
        }
    }

    public var chipSelectedBG: Color {
        isDark ? .white : .black
    }

    public var chipSelectedFG: Color {
        isDark ? .black : .white
    }

    public var chipIdleBG: Color {
        surfaceRaised
    }

    public var chipIdleFG: Color {
        textPrimary
    }

    public var accent: Color {
        Color.accentColor
    }

    // Radii & Spacing constants
    public static let cardRadius: CGFloat = 14
    public static let panelBottomRadius: CGFloat = 24
    public static let popoverRadius: CGFloat = 16
    public static let roundButtonSize: CGFloat = 32
    public static let hoverControlSize: CGFloat = 26
    public static let gridUnit: CGFloat = 8
    public static let cardGap: CGFloat = 10
    public static let panelPadding: CGFloat = 16
    public static let stripCardSize = CGSize(width: 190, height: 130)

    // Motion
    public static func notchSpring(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.12)
            : .spring(response: 0.35, dampingFraction: 0.8)
    }

    public static func hoverFade(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.01) : .easeInOut(duration: 0.12)
    }
}

public extension CollectionTint {
    var color: Color {
        let c = rgbComponents
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

public extension ParsedColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b, opacity: a)
    }
}

public extension AppearancePreference {
    var preferredSwiftUIScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        case .system: return nil
        }
    }
}
