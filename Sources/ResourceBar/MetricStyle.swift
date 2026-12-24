import AppKit

/// Colors and warning levels shared by the menu bar and the panel, so a reading
/// always looks the same in both.
enum MetricColor {
    static let cpu = NSColor.systemCyan
    static let memory = NSColor.systemPurple
    // Pinker than the system pink, which is hard to tell from the upload red.
    static let temperature = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.42, blue: 0.75, alpha: 1)
            : NSColor(srgbRed: 0.85, green: 0.22, blue: 0.58, alpha: 1)
    }
    // The system yellow is too pale to read on a light background.
    static let battery = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemYellow
            : NSColor(srgbRed: 0.70, green: 0.53, blue: 0, alpha: 1)
    }
    static let download = NSColor.systemBlue
    static let upload = NSColor.systemRed
    static let diskRead = NSColor.systemGreen
    static let diskWrite = NSColor.systemOrange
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
