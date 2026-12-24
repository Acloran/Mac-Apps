import AppKit

/// Colors and warning levels shared by the menu bar and the panel, so a reading
/// always looks the same in both.
///
/// Each card has one color, chosen to be easy to tell from the other five. The
/// second line of a pair is a softer shade of its card's color.
enum MetricColor {
    static let cpu = adaptive(light: 0xB98A00, dark: 0xFFD60A)
    static let memory = adaptive(light: 0xC62FB0, dark: 0xF04FB8)
    static let battery = adaptive(light: 0x2F8A1F, dark: 0x22B84A)
    static let temperature = adaptive(light: 0xD63C0A, dark: 0xFF7A1A)
    static let download = adaptive(light: 0x1F5FE0, dark: 0x0A84FF)
    static let upload = adaptive(light: 0x0B2A6B, dark: 0xA9D2FF)
    static let diskRead = adaptive(light: 0x0899A8, dark: 0x40E0E0)
    static let diskWrite = adaptive(light: 0x04474F, dark: 0xD2FAFA)

    private static func adaptive(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

enum MetricLevel {
    case normal
    case warning
    case critical

    /// Nil at the normal level, which uses the regular text color.
    var color: NSColor? {
        switch self {
        case .normal:
            return nil
        case .warning:
            return .systemOrange
        case .critical:
            return .systemRed
        }
    }

    static func cpu(_ usage: Double) -> MetricLevel {
        level(usage, warning: 0.75, critical: 0.9)
    }

    static func memory(_ pressure: Double) -> MetricLevel {
        level(pressure, warning: 0.7, critical: 0.9)
    }

    static func temperature(_ celsius: Double) -> MetricLevel {
        level(celsius, warning: 80, critical: 95)
    }

    private static func level(_ value: Double, warning: Double, critical: Double) -> MetricLevel {
        value >= critical ? .critical : value >= warning ? .warning : .normal
    }
}
