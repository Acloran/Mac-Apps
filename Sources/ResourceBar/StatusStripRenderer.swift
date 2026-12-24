import AppKit

enum DisplayMode: String, CaseIterable {
    case full
    case reduced
    case tiny

    var title: String {
        switch self {
        case .full:
            return "Full"
        case .reduced:
            return "Reduced"
        case .tiny:
            return "Tiny"
        }
    }
}

enum StatusStripRenderer {
    static let height: CGFloat = 24

    static func width(for mode: DisplayMode) -> CGFloat {
        switch mode {
        case .full:
            return 224
        case .reduced:
            return 105
        case .tiny:
            return 52
        }
    }

    /// Everything the strip shows. macOS spends far more on replacing a menu bar
    /// image than on drawing it, so callers compare strips and skip equal ones.
    struct Strip: Equatable {
        fileprivate struct Item: Equatable {
            let text: String
            let x: CGFloat
            let y: CGFloat
            let font: NSFont
            let color: NSColor
        }

        fileprivate let width: CGFloat
        fileprivate let items: [Item]
    }

    static func strip(for snapshot: MetricsSnapshot, mode: DisplayMode, appearance: NSAppearance) -> Strip {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let textColor = dark ? NSColor.white.withAlphaComponent(0.94) : NSColor.black.withAlphaComponent(0.84)
        let secondaryColor = dark ? NSColor.white.withAlphaComponent(0.62) : NSColor.black.withAlphaComponent(0.58)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8.4, weight: .semibold)
        let labelFont = NSFont.monospacedSystemFont(ofSize: 8, weight: .medium)

        let items: [Strip.Item]
        switch mode {
        case .full:
            items = fullItems(snapshot, font: font, labelFont: labelFont, textColor: textColor, secondaryColor: secondaryColor)
        case .reduced:
            items = reducedItems(snapshot, font: font, labelFont: labelFont, textColor: textColor, secondaryColor: secondaryColor)
        case .tiny:
            items = tinyItems(snapshot, font: font, labelFont: labelFont, textColor: textColor, secondaryColor: secondaryColor)
        }
        return Strip(width: width(for: mode), items: items)
    }

    static func image(for strip: Strip) -> NSImage {
        let image = NSImage(size: NSSize(width: strip.width, height: height), flipped: false) { _ in
            for item in strip.items {
                item.text.draw(
                    at: NSPoint(x: item.x, y: item.y),
                    withAttributes: [.font: item.font, .foregroundColor: item.color]
                )
            }
            return true
        }

        image.isTemplate = false
        return image
    }

    private static func fullItems(_ snapshot: MetricsSnapshot, font: NSFont, labelFont: NSFont, textColor: NSColor, secondaryColor: NSColor) -> [Strip.Item] {
        reducedItems(snapshot, font: font, labelFont: labelFont, textColor: textColor, secondaryColor: secondaryColor) + [
            Strip.Item(text: "D", x: 106, y: 13, font: labelFont, color: .systemBlue),
            Strip.Item(text: MetricFormatter.compactMegabytesPerSecond(snapshot.network.downBytesPerSecond), x: 118, y: 12, font: font, color: textColor),
            Strip.Item(text: "U", x: 106, y: 2, font: labelFont, color: .systemRed),
            Strip.Item(text: MetricFormatter.compactMegabytesPerSecond(snapshot.network.upBytesPerSecond), x: 118, y: 1, font: font, color: textColor),

            Strip.Item(text: "R", x: 164, y: 13, font: labelFont, color: .systemGreen),
            Strip.Item(text: MetricFormatter.compactMegabytesPerSecond(snapshot.disk.readBytesPerSecond), x: 176, y: 12, font: font, color: textColor),
            Strip.Item(text: "W", x: 164, y: 2, font: labelFont, color: .systemOrange),
            Strip.Item(text: MetricFormatter.compactMegabytesPerSecond(snapshot.disk.writeBytesPerSecond), x: 176, y: 1, font: font, color: textColor)
        ]
    }

    private static func reducedItems(_ snapshot: MetricsSnapshot, font: NSFont, labelFont: NSFont, textColor: NSColor, secondaryColor: NSColor) -> [Strip.Item] {
        [
            Strip.Item(text: "CPU", x: 0, y: 13, font: labelFont, color: secondaryColor),
            Strip.Item(text: MetricFormatter.fixedPercent(snapshot.cpuUsage), x: 21, y: 12, font: font, color: percentColor(snapshot.cpuUsage, warning: 0.75, critical: 0.9, fallback: textColor)),
            Strip.Item(text: MetricFormatter.temperature(snapshot.processorTemperature.celsius), x: 21, y: 1, font: font, color: processorTemperatureColor(snapshot.processorTemperature.celsius, fallback: textColor)),

            Strip.Item(text: "MP", x: 47, y: 13, font: labelFont, color: secondaryColor),
            Strip.Item(text: MetricFormatter.fixedPercent(snapshot.memory.pressurePercent), x: 72, y: 12, font: font, color: percentColor(snapshot.memory.pressure, warning: 0.7, critical: 0.9, fallback: textColor)),

            Strip.Item(text: "BAT", x: 47, y: 2, font: labelFont, color: secondaryColor),
            Strip.Item(text: batteryTime(snapshot.battery), x: 72, y: 1, font: font, color: textColor)
        ]
    }

    private static func tinyItems(_ snapshot: MetricsSnapshot, font: NSFont, labelFont: NSFont, textColor: NSColor, secondaryColor: NSColor) -> [Strip.Item] {
        [
            Strip.Item(text: "CPU", x: 0, y: 13, font: labelFont, color: secondaryColor),
            Strip.Item(text: MetricFormatter.fixedPercent(snapshot.cpuUsage), x: 24, y: 12, font: font, color: percentColor(snapshot.cpuUsage, warning: 0.75, critical: 0.9, fallback: textColor)),

            Strip.Item(text: "MP", x: 0, y: 2, font: labelFont, color: secondaryColor),
            Strip.Item(text: MetricFormatter.fixedPercent(snapshot.memory.pressurePercent), x: 24, y: 1, font: font, color: percentColor(snapshot.memory.pressure, warning: 0.7, critical: 0.9, fallback: textColor))
        ]
    }

    private static func batteryTime(_ battery: BatterySnapshot) -> String {
        if battery.isOnAC, let watts = battery.batteryPowerWatts, watts < -0.25 {
            return " OUT "
        }

        if battery.isCharging {
            return " CHG "
        }

        if battery.isOnAC, battery.secondsRemaining == nil {
            return "  AC "
        }

        return MetricFormatter.compactMinutes(battery.secondsRemaining)
    }

    private static func percentColor(_ ratio: Double, warning: Double, critical: Double, fallback: NSColor) -> NSColor {
        if ratio >= critical {
            return .systemRed
        }

        if ratio >= warning {
            return .systemOrange
        }

        return fallback
    }

    private static func processorTemperatureColor(_ celsius: Double?, fallback: NSColor) -> NSColor {
        guard let celsius else {
            return fallback
        }

        if celsius >= 95 {
            return .systemRed
        }

        if celsius >= 80 {
            return .systemOrange
        }

        return fallback
    }
}
